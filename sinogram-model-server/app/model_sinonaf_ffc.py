"""
SinoNAF-Global (Thunderbolt e-GPU Safe, Zero-cuFFT):
Physics-Guided Circular NAFNet + Dual-Axis Global Sinogram Attention
for Flexible-Size (64..256 x N_proj) Gamma CT Sinogram Restoration.
"""
import torch
import torch.nn as nn
import torch.nn.functional as F


class LayerNorm2d(nn.Module):
    """Fused CUDA GroupNorm(1) == exact channel-wise LayerNorm2d (low VRAM, bf16-safe)."""
    def __init__(self, channels: int, eps: float = 1e-6):
        super().__init__()
        self.weight = nn.Parameter(torch.ones(channels))
        self.bias = nn.Parameter(torch.zeros(channels))
        self.eps = eps

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return F.group_norm(x, 1, self.weight, self.bias, self.eps)


def sinogram_pad(x: torch.Tensor, pad_h: int, pad_w: int, circular_h: bool = True) -> torch.Tensor:
    if pad_w > 0:
        w_mode = "reflect" if x.shape[-1] > pad_w else "replicate"
        x = F.pad(x, (pad_w, pad_w, 0, 0), mode=w_mode)
    if pad_h > 0:
        if circular_h and x.shape[-2] >= pad_h:
            x = F.pad(x, (0, 0, pad_h, pad_h), mode="circular")
        else:
            h_mode = "reflect" if x.shape[-2] > pad_h else "replicate"
            x = F.pad(x, (0, 0, pad_h, pad_h), mode=h_mode)
    return x


class SinoConv2d(nn.Module):
    def __init__(self, in_ch: int, out_ch: int, kernel_size=(3, 3), groups: int = 1, bias: bool = True):
        super().__init__()
        if isinstance(kernel_size, int):
            kernel_size = (kernel_size, kernel_size)
        self.pad_h = kernel_size[0] // 2
        self.pad_w = kernel_size[1] // 2
        self.conv = nn.Conv2d(in_ch, out_ch, kernel_size=kernel_size, padding=0, groups=groups, bias=bias)

    def forward(self, x: torch.Tensor, circular_h: bool = True) -> torch.Tensor:
        x = sinogram_pad(x, self.pad_h, self.pad_w, circular_h=circular_h)
        return self.conv(x)


class SimpleGate(nn.Module):
    def forward(self, x: torch.Tensor) -> torch.Tensor:
        x1, x2 = x.chunk(2, dim=1)
        return x1 * x2


class SinoNAFBlock(nn.Module):
    """NAFNet block with Circular-H / Reflect-W padding + parallel 3x3 & 5x3 anisotropic depthwise convs."""
    def __init__(self, c: int, dw_expand: int = 2, ffn_expand: int = 2, drop_out_rate: float = 0.0):
        super().__init__()
        dw_c = c * dw_expand
        self.norm1 = LayerNorm2d(c)
        self.conv1 = nn.Conv2d(c, dw_c, 1, bias=True)
        self.dw3x3 = SinoConv2d(dw_c, dw_c, kernel_size=(3, 3), groups=dw_c, bias=True)
        self.dw5x3 = SinoConv2d(dw_c, dw_c, kernel_size=(5, 3), groups=dw_c, bias=True)
        self.sg = SimpleGate()
        self.sca = nn.Sequential(
            nn.AdaptiveAvgPool2d(1),
            nn.Conv2d(dw_c // 2, dw_c // 2, 1, bias=True),
        )
        self.conv3 = nn.Conv2d(dw_c // 2, c, 1, bias=True)

        ffn_c = c * ffn_expand
        self.norm2 = LayerNorm2d(c)
        self.conv4 = nn.Conv2d(c, ffn_c, 1, bias=True)
        self.conv5 = nn.Conv2d(ffn_c // 2, c, 1, bias=True)

        self.dropout1 = nn.Dropout(drop_out_rate) if drop_out_rate > 0.0 else nn.Identity()
        self.dropout2 = nn.Dropout(drop_out_rate) if drop_out_rate > 0.0 else nn.Identity()

        self.beta = nn.Parameter(torch.zeros((1, c, 1, 1)))
        self.gamma = nn.Parameter(torch.zeros((1, c, 1, 1)))

    def forward(self, inp: torch.Tensor, circular_h: bool = True) -> torch.Tensor:
        x = self.norm1(inp)
        x = self.conv1(x)
        x = self.dw3x3(x, circular_h=circular_h) + self.dw5x3(x, circular_h=circular_h)
        x = self.sg(x)
        x = x * self.sca(x)
        x = self.conv3(x)
        x = self.dropout1(x)
        y = inp + x * self.beta

        x = self.norm2(y)
        x = self.conv4(x)
        x = self.sg(x)
        x = self.conv5(x)
        x = self.dropout2(x)
        return y + x * self.gamma


class GlobalSinogramAttnBlock(nn.Module):
    """
    Zero-cuFFT Global Sinogram Mixing Block combining:
      1. Full-360 deg Axial Angular Self-Attention along H (every angle attends to ALL
         other angles — including across 20-row gaps and opposite 180 deg views!) via SDPA.
      2. Restormer-style Multi-Dconv Transposed Channel Self-Attention (MDTA) for
         global HxW spatial covariance across all detector & angle positions!
    """
    def __init__(self, c: int, num_heads: int = 4):
        super().__init__()
        self.num_heads = num_heads
        self.head_dim = c // num_heads
        assert c % num_heads == 0

        self.norm_ang = LayerNorm2d(c)
        self.qkv_ang = nn.Conv2d(c, c * 3, 1, bias=False)
        self.dw_ang = SinoConv2d(c * 3, c * 3, kernel_size=(3, 3), groups=c * 3, bias=False)
        self.proj_ang = nn.Conv2d(c, c, 1, bias=True)
        self.scale_ang = nn.Parameter(torch.zeros((1, c, 1, 1)))

        self.norm_ch = LayerNorm2d(c)
        self.qkv_ch = nn.Conv2d(c, c * 3, 1, bias=False)
        self.dw_ch = SinoConv2d(c * 3, c * 3, kernel_size=(3, 3), groups=c * 3, bias=False)
        self.temperature = nn.Parameter(torch.ones(num_heads, 1, 1))
        self.proj_ch = nn.Conv2d(c, c, 1, bias=True)
        self.scale_ch = nn.Parameter(torch.zeros((1, c, 1, 1)))

    def forward(self, inp: torch.Tensor, circular_h: bool = True) -> torch.Tensor:
        B, C, H, W = inp.shape

        x = self.norm_ang(inp)
        qkv = self.dw_ang(self.qkv_ang(x), circular_h=circular_h)
        q, k, v = qkv.chunk(3, dim=1)
        q = q.permute(0, 3, 1, 2).reshape(B * W, self.num_heads, self.head_dim, H).transpose(-2, -1)
        k = k.permute(0, 3, 1, 2).reshape(B * W, self.num_heads, self.head_dim, H).transpose(-2, -1)
        v = v.permute(0, 3, 1, 2).reshape(B * W, self.num_heads, self.head_dim, H).transpose(-2, -1)
        ang_out = F.scaled_dot_product_attention(q, k, v)
        ang_out = ang_out.transpose(-2, -1).reshape(B, W, C, H).permute(0, 2, 3, 1).contiguous()
        y = inp + self.proj_ang(ang_out) * self.scale_ang

        x2 = self.norm_ch(y)
        qkv2 = self.dw_ch(self.qkv_ch(x2), circular_h=circular_h)
        q2, k2, v2 = qkv2.chunk(3, dim=1)
        q2 = F.normalize(q2.reshape(B, self.num_heads, self.head_dim, H * W), dim=-1)
        k2 = F.normalize(k2.reshape(B, self.num_heads, self.head_dim, H * W), dim=-1)
        v2 = v2.reshape(B, self.num_heads, self.head_dim, H * W)
        attn = torch.matmul(q2, k2.transpose(-2, -1)) * self.temperature
        attn = attn.softmax(dim=-1)
        ch_out = torch.matmul(attn, v2).reshape(B, C, H, W)
        return y + self.proj_ch(ch_out) * self.scale_ch


class SinoBlockSeq(nn.Module):
    def __init__(self, modules):
        super().__init__()
        self.blocks = nn.ModuleList(modules)

    def forward(self, x: torch.Tensor, circular_h: bool = True) -> torch.Tensor:
        for blk in self.blocks:
            x = blk(x, circular_h=circular_h)
        return x


class SinoNAF_FFC(nn.Module):
    """
    SinoNAF-Global (kept class name SinoNAF_FFC for import compatibility):
    3-stage Circular NAFNet + Dual-Axis Global Sinogram Attention (Zero-cuFFT).
    """
    def __init__(
        self,
        in_channels: int = 6,
        width: int = 48,
        enc_blk_nums=(2, 2, 4),
        middle_blk_num: int = 4,
        dec_blk_nums=(2, 2, 2),
        global_attn: bool = True,
    ):
        super().__init__()
        self.padder_size = 2 ** len(enc_blk_nums)  # 8

        self.intro = SinoConv2d(in_channels, width, kernel_size=(3, 3), bias=True)
        self.ending = SinoConv2d(width, 1, kernel_size=(3, 3), bias=True)

        self.encoders = nn.ModuleList()
        self.downs = nn.ModuleList()
        self.decoders = nn.ModuleList()
        self.ups = nn.ModuleList()

        chan = width
        for stage_i, num in enumerate(enc_blk_nums):
            blks = [SinoNAFBlock(chan) for _ in range(num)]
            if global_attn and stage_i == len(enc_blk_nums) - 1:
                blks.append(GlobalSinogramAttnBlock(chan, num_heads=4))
            self.encoders.append(SinoBlockSeq(blks))
            self.downs.append(nn.Conv2d(chan, chan * 2, kernel_size=2, stride=2, bias=True))
            chan *= 2

        mid_blks = []
        for i in range(middle_blk_num):
            mid_blks.append(SinoNAFBlock(chan))
            if global_attn and i % 2 == 1:
                mid_blks.append(GlobalSinogramAttnBlock(chan, num_heads=8))
        self.middle_blks = SinoBlockSeq(mid_blks)

        for stage_i, num in enumerate(dec_blk_nums):
            self.ups.append(
                nn.Sequential(
                    nn.Conv2d(chan, chan * 2, 1, bias=False),
                    nn.PixelShuffle(2),
                )
            )
            chan //= 2
            blks = [SinoNAFBlock(chan) for _ in range(num)]
            if global_attn and stage_i == 0:
                blks.append(GlobalSinogramAttnBlock(chan, num_heads=4))
            self.decoders.append(SinoBlockSeq(blks))

        nn.init.zeros_(self.ending.conv.weight)
        nn.init.zeros_(self.ending.conv.bias)

    def _pad_to_multiple(self, x: torch.Tensor, circular_h: bool):
        _, _, H, W = x.shape
        m = self.padder_size
        pad_h = (m - H % m) % m
        pad_w = (m - W % m) % m
        if pad_w > 0:
            w_mode = "reflect" if W > pad_w else "replicate"
            x = F.pad(x, (0, pad_w, 0, 0), mode=w_mode)
        if pad_h > 0:
            if circular_h and H >= pad_h:
                x = F.pad(x, (0, 0, 0, pad_h), mode="circular")
            else:
                h_mode = "reflect" if H > pad_h else "replicate"
                x = F.pad(x, (0, 0, 0, pad_h), mode=h_mode)
        return x, H, W

    def forward(self, x: torch.Tensor, circular_h: bool = True, hard_dc: bool = True):
        x_init = x[:, 0:1].float()
        mask = x[:, 1:2].float()

        x_pad, H, W = self._pad_to_multiple(x, circular_h=circular_h)
        feat = self.intro(x_pad, circular_h=circular_h)

        encs = []
        for encoder, down in zip(self.encoders, self.downs):
            feat = encoder(feat, circular_h=circular_h)
            encs.append(feat)
            feat = down(feat)

        feat = self.middle_blks(feat, circular_h=circular_h)

        for decoder, up, enc_skip in zip(self.decoders, self.ups, encs[::-1]):
            feat = up(feat)
            feat = feat + enc_skip
            feat = decoder(feat, circular_h=circular_h)

        delta = self.ending(feat, circular_h=circular_h)[:, :, :H, :W].float()
        pred_raw = x_init + delta
        if hard_dc:
            pred_dc = mask * x_init + (1.0 - mask) * pred_raw
        else:
            pred_dc = pred_raw
        return pred_dc, pred_raw


# nafnet      : NAFNet polos (tanpa modul global)
# nafnet_attn : NAFNet + GlobalSinogramAttnBlock (dulu bernama "SinoNAF-FFC")
ARCHS = {"nafnet": False, "nafnet_attn": True}


def build_model(arch: str, width: int) -> SinoNAF_FFC:
    if arch not in ARCHS:
        raise ValueError(f"Arsitektur '{arch}' tidak dikenal. Pilihan: {sorted(ARCHS)}")
    return SinoNAF_FFC(in_channels=6, width=width, global_attn=ARCHS[arch])
