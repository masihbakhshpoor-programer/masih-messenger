import 'package:flutter/material.dart';

/// Opaque cover shown over the WHOLE app while a capture is in
/// progress (iOS) or the browser tab lost focus (Web), for non-admin
/// users. Owned by HomeShell — it wraps every screen, so the chat
/// list and its message previews are hidden too, not just the chat
/// page. (Android blocks the capture outright with FLAG_SECURE, so
/// this overlay is the fallback path there.)
class CaptureCover extends StatelessWidget {
  const CaptureCover({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock, size: 56, color: Colors.white54),
            SizedBox(height: 12),
            Text(
              'محتوای چت محافظت شده است',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
            SizedBox(height: 4),
            Text(
              'اسکرین‌شات و ضبط این چت غیرفعال است',
              style: TextStyle(color: Colors.white38, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
