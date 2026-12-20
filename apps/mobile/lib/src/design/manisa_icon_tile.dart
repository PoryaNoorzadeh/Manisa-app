import 'package:flutter/material.dart';

import 'manisa_theme.dart';

final class ManisaIconTile extends StatelessWidget {
  const ManisaIconTile(this.icon, {super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: ManisaColors.mint,
      borderRadius: BorderRadius.circular(13),
    ),
    child: SizedBox.square(
      dimension: 42,
      child: Icon(icon, size: 22, color: ManisaColors.tealPressed),
    ),
  );
}
