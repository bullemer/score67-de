import 'package:flutter/material.dart';

/// Basketball play modes: regular 5 on 5, or 3x3 (a basket counts 1, from
/// behind the arc 2, free throws 1; no 3-pointers). Stored by the server as
/// the game state's "variant" (absent = 5 on 5).
const basketballVariants = ['5x5', '3x3'];

/// Format a new 3x3 game starts with: one period of 10 minutes, 3 players.
const threeByThreePeriods = 1, threeByThreeMinutes = 10, threeByThreeLineup = 3;

bool isThreeByThree(Map? state) => state?['variant'] == '3x3';

/// "5 gegen 5" / "3x3" choice with a one-line rule note for 3x3.
class BasketballVariantChoice extends StatelessWidget {
  final String value;
  final String Function(String) t;
  final ValueChanged<String>? onChanged;
  const BasketballVariantChoice({
    super.key,
    required this.value,
    required this.t,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        children: [
          for (final variant in basketballVariants)
            ChoiceChip(
              key: ValueKey('variant-$variant'),
              label: Text(t('basketball.variant.$variant')),
              selected: value == variant,
              onSelected: onChanged == null ? null : (_) => onChanged!(variant),
            ),
        ],
      ),
      if (value == '3x3')
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            t('basketball.variant.note'),
            style: const TextStyle(color: Color(0xffb5c2d4)),
          ),
        ),
    ],
  );
}
