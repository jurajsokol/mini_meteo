import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef SystemPalette = ({
  Color light,
  Color dark,
  Color lightContainer,
  Color darkContainer,
});

class AndroidColors {
  static const _channel = OptionalMethodChannel('sk.minimeteo/colors');

  static Future<SystemPalette?> read() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    final values = await _channel.invokeMapMethod<String, int>('palette');
    if (values == null) return null;
    return (
      light: Color(values['light']!),
      dark: Color(values['dark']!),
      lightContainer: Color(values['lightContainer']!),
      darkContainer: Color(values['darkContainer']!),
    );
  }
}
