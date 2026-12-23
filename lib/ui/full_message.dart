import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shows a long message in full, selectable, with a Copy button (for error texts that do not fit on screen).
Future<void> showFullMessage(BuildContext context, String text, {String title = 'Message'}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(child: SelectableText(text, style: const TextStyle(fontSize: 13))),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Copied to the clipboard')));
            }
          },
          child: const Text('Copy'),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}
