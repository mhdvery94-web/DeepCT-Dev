/** What a model does with an upload. Mirrors `Model::TASKS` in the API. */
export type ModelTask = "frame_interpolation" | "sinogram_restoration";

export type SinogramDetail = {
  source: string;
  status: "restored" | "rejected";
  frame?: string;
  missingRows?: number;
  totalRows?: number;
  widestGapRows?: number;
  widestGapPercent?: number;
  /** The gap is wide enough that the restored rows need checking. */
  warning: boolean;
  reasonCode?: string;
  reason?: string;
};

/** Anything unknown is a CT frame model, which is what every model was before tasks existed. */
export function modelTask(row: unknown): ModelTask {
  return (row as { task?: unknown } | undefined)?.task === "sinogram_restoration" ? "sinogram_restoration" : "frame_interpolation";
}

const text = (value: unknown) => (typeof value === "string" && value ? value : undefined);
const count = (value: unknown) => (typeof value === "number" && Number.isFinite(value) ? value : undefined);

export function parseSinogramDetails(value: unknown): SinogramDetail[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((row): SinogramDetail[] => {
    const source = text(row?.source);
    if (!source || (row.status !== "restored" && row.status !== "rejected")) return [];
    return [{
      source,
      status: row.status,
      frame: text(row.frame),
      missingRows: count(row.missing_rows),
      totalRows: count(row.total_rows),
      widestGapRows: count(row.widest_gap_rows),
      widestGapPercent: count(row.widest_gap_percent),
      warning: row.quality === "warning",
      reasonCode: text(row.reason_code),
      reason: text(row.reason),
    }];
  });
}

const englishReasons: Record<string, string> = {
  not_tiff: "The file is not a readable TIFF.",
  not_single_image: "The file must hold one grayscale image.",
  not_16bit: "The sinogram must be a 16-bit TIFF.",
  width_out_of_range: "The sinogram must be 64 to 256 pixels wide.",
  height_out_of_range: "The number of projections is outside the supported range.",
  no_missing_rows: "No projection rows are missing from this sinogram.",
  gap_too_wide: "The widest gap is above 30% of the sinogram height.",
};

/** The model server answers in Indonesian; known codes are translated. */
export function sinogramReason(detail: Pick<SinogramDetail, "reasonCode" | "reason">, locale: string): string {
  const translated = locale === "id" ? undefined : englishReasons[detail.reasonCode ?? ""];
  return translated ?? detail.reason ?? detail.reasonCode ?? "";
}
