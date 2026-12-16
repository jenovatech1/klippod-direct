import 'package:flutter/material.dart';

class TimeInput extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;
  final String hintText;

  const TimeInput({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
    this.hintText = 'mm:ss atau ss',
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        isDense: true,
      ),
      keyboardType: TextInputType.number,
      onChanged: onChanged,
    );
  }
}
