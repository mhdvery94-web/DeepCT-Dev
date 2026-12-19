import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'scale_tap_button.dart';

/// Descriptor for one item in [CurvedBottomNavBar].
class CurvedNavItem {
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final int badge;

  const CurvedNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.badge = 0,
  });
}

/// Slim bottom navigation bar with a subtle top curve cradle and a centered
/// elevated circular deep-navy `+` FAB.
///
/// Expects exactly 4 [items] (2 on the left of the FAB, 2 on the right).
class CurvedBottomNavBar extends StatelessWidget {
  final List<CurvedNavItem> items;

  /// Active index among [items], or `-1` if the user is on a section outside
  /// the 4 primary bottom tabs (e.g., opened via the `+` FAB or drawer).
  final int selectedIndex;

  final ValueChanged<int> onItemSelected;
  final VoidCallback onCenterFabTap;
  final String fabTooltip;

  const CurvedBottomNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onItemSelected,
    required this.onCenterFabTap,
    this.fabTooltip = 'Aksi Cepat',
  }) : assert(items.length == 4, 'CurvedBottomNavBar requires 4 items.');

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return SizedBox(
      height: 76 + bottomInset,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          // Curved white surface with subtle top border shadow
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 64 + bottomInset,
            child: CustomPaint(
              painter: _CurvedNavBackgroundPainter(),
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: Row(
                  children: [
                    Expanded(
                      child: _NavTabButton(
                        item: items[0],
                        selected: selectedIndex == 0,
                        disableAnim: disableAnim,
                        onTap: () => onItemSelected(0),
                      ),
                    ),
                    Expanded(
                      child: _NavTabButton(
                        item: items[1],
                        selected: selectedIndex == 1,
                        disableAnim: disableAnim,
                        onTap: () => onItemSelected(1),
                      ),
                    ),
                    const SizedBox(width: 72), // Room for center elevated FAB
                    Expanded(
                      child: _NavTabButton(
                        item: items[2],
                        selected: selectedIndex == 2,
                        disableAnim: disableAnim,
                        onTap: () => onItemSelected(2),
                      ),
                    ),
                    Expanded(
                      child: _NavTabButton(
                        item: items[3],
                        selected: selectedIndex == 3,
                        disableAnim: disableAnim,
                        onTap: () => onItemSelected(3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Centered elevated circular deep-navy '+' FAB
          Positioned(
            bottom: 24 + bottomInset,
            child: Semantics(
              button: true,
              label: fabTooltip,
              child: Tooltip(
                message: fabTooltip,
                child: ScaleTapButton(
                  onTap: onCenterFabTap,
                  borderRadius: AppRadius.pillBorder,
                  child: Container(
                    key: const Key('curved-nav-fab'),
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppColors.navyPrimary, AppColors.navySurface],
                      ),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.surfaceCard,
                        width: 3,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.navyPrimary.withValues(alpha: 0.32),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.add_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavTabButton extends StatelessWidget {
  final CurvedNavItem item;
  final bool selected;
  final bool disableAnim;
  final VoidCallback onTap;

  const _NavTabButton({
    required this.item,
    required this.selected,
    required this.disableAnim,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.navyPrimary : AppColors.textMuted;

    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: disableAnim
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: selected ? AppColors.navySoft : Colors.transparent,
                  borderRadius: AppRadius.pillBorder,
                ),
                child: Icon(
                  selected ? item.activeIcon : item.icon,
                  size: 21,
                  color: color,
                ),
              ),
              if (item.badge > 0)
                Positioned(
                  right: 2,
                  top: -2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: const BoxDecoration(
                      color: AppColors.crimsonAccent,
                      borderRadius: AppRadius.pillBorder,
                    ),
                    child: Text(
                      item.badge > 99 ? '99+' : '${item.badge}',
                      style: AppTextStyles.tabular(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.outfit(
              fontSize: 10,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _CurvedNavBackgroundPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.width / 2;
    const notchRadius = 34.0;
    const notchShoulder = 18.0;

    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(center - notchRadius - notchShoulder, 0)
      ..cubicTo(
        center - notchRadius - 4,
        0,
        center - notchRadius,
        24,
        center,
        24,
      )
      ..cubicTo(
        center + notchRadius,
        24,
        center + notchRadius + 4,
        0,
        center + notchRadius + notchShoulder,
        0,
      )
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    // Subtle elevation shadow
    canvas.drawShadow(
      path,
      AppColors.navyPrimary.withValues(alpha: 0.14),
      10,
      false,
    );

    canvas.drawPath(path, Paint()..color = AppColors.surfaceCard);

    // Subtle top border stroke
    final borderPath = Path()
      ..moveTo(0, 0)
      ..lineTo(center - notchRadius - notchShoulder, 0)
      ..cubicTo(
        center - notchRadius - 4,
        0,
        center - notchRadius,
        24,
        center,
        24,
      )
      ..cubicTo(
        center + notchRadius,
        24,
        center + notchRadius + 4,
        0,
        center + notchRadius + notchShoulder,
        0,
      )
      ..lineTo(size.width, 0);

    canvas.drawPath(
      borderPath,
      Paint()
        ..color = AppColors.borderSubtle
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
