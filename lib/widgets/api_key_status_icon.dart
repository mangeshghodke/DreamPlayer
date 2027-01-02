import 'package:flutter/material.dart';

/// Verification state for an API-key field.
enum ApiKeyStatus { none, loading, verified }

/// Suffix indicator for an API-key text field: nothing while idle, a small
/// spinner while the key is being verified, a green check once verified.
/// Used as `InputDecoration.suffixIcon` in the TMDB and TheTVDB dialogs.
class ApiKeyStatusIcon extends StatelessWidget {
  const ApiKeyStatusIcon(this.status, {super.key});

  final ApiKeyStatus status;

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      ApiKeyStatus.none => const SizedBox.shrink(),
      ApiKeyStatus.loading => const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ApiKeyStatus.verified =>
        const Icon(Icons.check_circle, color: Colors.greenAccent, size: 20),
    };
  }
}
