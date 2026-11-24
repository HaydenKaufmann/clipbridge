import 'package:flutter/material.dart';

/// Shows [message] in a snack bar, replacing any showing. Blocks report the
/// result of what they did this way.
void showBlockNotice(BuildContext context, String message, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action));
}
