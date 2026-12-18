import 'dart:ffi';

// Thin wrapper over user32.dll so a phone can drive this PC's mouse and keyboard.

final DynamicLibrary _user32 = DynamicLibrary.open('user32.dll');

final int Function(int, int) _setCursorPos = _user32
    .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>('SetCursorPos');
final void Function(int, int, int, int, int) _mouseEvent = _user32.lookupFunction<
    Void Function(Uint32, Uint32, Uint32, Uint32, UintPtr),
    void Function(int, int, int, int, int)>('mouse_event');
final void Function(int, int, int, int) _keybdEvent = _user32.lookupFunction<
    Void Function(Uint8, Uint8, Uint32, UintPtr),
    void Function(int, int, int, int)>('keybd_event');
final int Function(int) _getSystemMetrics =
    _user32.lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');
final int Function(int) _vkKeyScan =
    _user32.lookupFunction<Int16 Function(Uint16), int Function(int)>('VkKeyScanW');
final int Function(int, int) _mapVirtualKey = _user32
    .lookupFunction<Uint32 Function(Uint32, Uint32), int Function(int, int)>('MapVirtualKeyW');

class InputInjector {
  static const _leftDown = 0x0002, _leftUp = 0x0004;
  static const _rightDown = 0x0008, _rightUp = 0x0010;
  static const _wheel = 0x0800;
  static const _keyUp = 0x0002, _extended = 0x0001;

  bool _lDown = false, _rDown = false;

  int get screenW => _getSystemMetrics(0);
  int get screenH => _getSystemMetrics(1);

  void moveNorm(double x, double y) {
    final px = (x.clamp(0.0, 1.0) * (screenW - 1)).round();
    final py = (y.clamp(0.0, 1.0) * (screenH - 1)).round();
    _setCursorPos(px, py);
  }

  void mouseDown(bool right) {
    if (right) {
      _rDown = true;
      _mouseEvent(_rightDown, 0, 0, 0, 0);
    } else {
      _lDown = true;
      _mouseEvent(_leftDown, 0, 0, 0, 0);
    }
  }

  void mouseUp(bool right) {
    if (right) {
      _rDown = false;
      _mouseEvent(_rightUp, 0, 0, 0, 0);
    } else {
      _lDown = false;
      _mouseEvent(_leftUp, 0, 0, 0, 0);
    }
  }

  void click(bool right) {
    mouseDown(right);
    mouseUp(right);
  }

  void wheel(int delta) => _mouseEvent(_wheel, 0, 0, delta & 0xFFFFFFFF, 0);

  /// Releases anything still held when a phone disconnects.
  void releaseAll() {
    if (_lDown) mouseUp(false);
    if (_rDown) mouseUp(true);
  }

  static bool _isExtended(int vk) =>
      (vk >= 0x21 && vk <= 0x28) || vk == 0x2D || vk == 0x2E || vk == 0x5B || vk == 0x5C;

  void keyDown(int vk) =>
      _keybdEvent(vk, _mapVirtualKey(vk, 0), _isExtended(vk) ? _extended : 0, 0);

  void keyUp(int vk) => _keybdEvent(
      vk, _mapVirtualKey(vk, 0), _keyUp | (_isExtended(vk) ? _extended : 0), 0);

  void keyTap(int vk) {
    keyDown(vk);
    keyUp(vk);
  }

  /// Presses all keys in order, then releases them in reverse (e.g. Alt+Tab).
  void combo(List<int> vks) {
    for (final k in vks) {
      keyDown(k);
    }
    for (final k in vks.reversed) {
      keyUp(k);
    }
  }

  void typeText(String text) {
    for (final unit in text.codeUnits) {
      if (unit == 10 || unit == 13) {
        keyTap(0x0D);
        continue;
      }
      final r = _vkKeyScan(unit);
      if (r == -1) continue;
      final vk = r & 0xFF;
      final mods = (r >> 8) & 0xFF;
      if (mods & 1 != 0) keyDown(0x10);
      if (mods & 2 != 0) keyDown(0x11);
      if (mods & 4 != 0) keyDown(0x12);
      keyTap(vk);
      if (mods & 4 != 0) keyUp(0x12);
      if (mods & 2 != 0) keyUp(0x11);
      if (mods & 1 != 0) keyUp(0x10);
    }
  }
}
