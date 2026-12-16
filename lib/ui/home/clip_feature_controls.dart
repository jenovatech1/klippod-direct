import 'package:flutter/material.dart';

import 'package:klippod/state/clip_form.dart';
import 'package:klippod/theme/app_theme.dart';
import 'package:klippod/ui/design/klippod_ui.dart';

class ClipFeatureControls extends StatelessWidget {
  const ClipFeatureControls({
    super.key,
    required this.state,
    required this.notifier,
  });

  final ClipFormState state;
  final ClipFormNotifier notifier;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: KlippodUi.borderMd,
        border: Border.all(color: AppTheme.separator),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Title + TTS intro'),
            value: state.titleIntroTts,
            onChanged: notifier.setTitleIntroTts,
          ),
          if (state.hasStockApiKey)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('B-Roll (stok)'),
              subtitle: const Text(
                'Sisip foto/video Pexels/Pixabay otomatis untuk klip ≥20 detik',
              ),
              value: state.brollInsert,
              onChanged: notifier.setBrollInsert,
            ),
        ],
      ),
    );
  }
}
