import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

class MjFaselLogo extends StatelessWidget {
  const MjFaselLogo({super.key, this.width = 200});

  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'MJ Fasel',
    image: true,
    excludeSemantics: true,
    child: SizedBox(
      width: width,
      child: const FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          textDirection: TextDirection.ltr,
          children: [
            SizedBox.square(
              dimension: 60,
              child: Image(image: AssetImage('assets/images/icon.png')),
            ),
            SizedBox(width: 12),
            Text(
              'FASEL',
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontFamily: 'ThmanyahSans',
                fontSize: 41,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
                height: 1,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
