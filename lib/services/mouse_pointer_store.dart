import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Mouse pointer (remote D-pad)": on Android TV / Google TV, shows a virtual
/// cursor that the remote's D-pad moves and OK/center clicks, for users whose
/// D-pad focus traversal is unreliable. Off by default - D-pad focus is the
/// normal TV interaction. On the player screen the pointer hides together
/// with the auto-hiding controls.
///
/// The pref key is read as `flutter.dreamplayer.mousePointer` natively.
class MousePointerStore extends ChangeNotifier {
  MousePointerStore._();

  static const String prefsKey = 'dreamplayer.mousePointer';

  static final MousePointerStore instance = MousePointerStore._();

  bool _enabled = false;

  /// Default OFF: D-pad focus is the normal TV interaction.
  bool get enabled => _enabled;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(prefsKey) ?? false;
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, value);
    notifyListeners();
  }
}
