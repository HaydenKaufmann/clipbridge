import 'package:flutter/material.dart';

/// Shows [message] in a snack bar, replacing any showing. Blocks report the
/// result of what they did this way.
void showBlockNotice(BuildContext context, String message, {SnackBarAction? action}) =>
    ScaffoldMessenger.of(context).notice(message, action: action);

/// Every notice in the app goes through here, so a new one always replaces
/// the one showing. Use it on a messenger captured before an `await`.
extension CbNotice on ScaffoldMessengerState {
  void notice(String message, {SnackBarAction? action}) {
    hideCurrentSnackBar();
    showSnackBar(SnackBar(content: Text(message), action: action));
  }
}
