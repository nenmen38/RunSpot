import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

class CompactActionTile extends StatelessWidget {
  const CompactActionTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.trailing,
    super.key,
  });

  final IconData icon;
  final Widget title;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsetsDirectional.only(start: 12),
    minLeadingWidth: 20,
    horizontalTitleGap: 10,
    minTileHeight: 48,
    minVerticalPadding: 8,
    iconColor: AppColors.gray,
    titleTextStyle: Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: AppColors.ink, fontWeight: FontWeight.w600),
    leading: Icon(icon, size: 20),
    title: title,
    trailing: SizedBox(
      width: 48,
      child: trailing ?? const Icon(Icons.chevron_right, size: 20),
    ),
    onTap: onTap,
  );
}
