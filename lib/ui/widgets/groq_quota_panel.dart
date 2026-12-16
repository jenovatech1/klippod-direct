import 'package:flutter/material.dart';

import '../../services/groq_usage.dart';

class GroqQuotaPanel extends StatelessWidget {
  final GroqUsageInfo? usage;
  final int audioSecondsThisJob;
  final String phase;

  const GroqQuotaPanel({
    super.key,
    required this.usage,
    this.audioSecondsThisJob = 60,
    this.phase = 'whisper',
  });

  @override
  Widget build(BuildContext context) {
    final lines = buildGroqQuotaLines(
      usage,
      audioSecondsThisJob: audioSecondsThisJob,
      phase: phase,
    );
    if (lines.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Kuota Groq', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('${line.label}: ${line.value}'),
              ),
          ],
        ),
      ),
    );
  }
}
