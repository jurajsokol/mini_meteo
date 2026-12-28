import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart';

import '../models/sample.dart';
import '../views/display.dart';

typedef WidgetStation = ({String id, String name});

/// Keeps the Android launcher snapshot independent of the current chart and app colors.
class HomeWidget {
  HomeWidget({
    this._channel = const OptionalMethodChannel('sk.minimeteo/widget'),
  });
  final MethodChannel _channel;
  WidgetStation? _station;
  Sample? _sample;
  bool? _override;
  int _revision = 0;

  Future<WidgetStation?> current({bool waitForWorker = false}) async {
    try {
      if (waitForWorker) await _channel.invokeMethod<void>('ready');
      final row = await _channel.invokeMapMethod<String, String>('current');
      if (row != null) _station = (id: row['id']!, name: row['name']!);
    } on PlatformException {
      // The launcher is optional. Its absence must not prevent login.
    }
    return _station;
  }

  Future<void> select(WidgetStation? station) async {
    if (station != null && station == _station) return;
    _station = station;
    _sample = null;
    await _publish();
  }

  Future<void> update(String id, Sample? sample) async {
    if (id != _station?.id || (sample != null && identical(sample, _sample))) {
      return;
    }
    _sample = sample;
    await _publish();
  }

  void setReplica(bool? dark) {
    if (dark == _override) return;
    _override = dark;
    if (_sample != null) _publish();
  }

  Future<void> _publish() async {
    final revision = ++_revision;
    final station = _station, sample = _sample;
    try {
      if (station == null) {
        await _channel.invokeMethod<void>('clear');
        return;
      }
      final data = <String, Object>{'id': station.id, 'name': station.name};
      if (sample != null) {
        final painter = DisplayPainter(sample, darkOverride: _override);
        data['dark'] = painter.dark;
        data['time'] = sample.measuredAt.millisecondsSinceEpoch;
        data['summary'] = [
          for (final metric in Metric.values)
            if (sample[metric] case final value?)
              '${metric.title} ${metric.format(value)}',
        ].join(', ');
        final recorder = PictureRecorder();
        painter.paint(Canvas(recorder), const Size.square(400));
        final picture = recorder.endRecording();
        final image = await picture.toImage(400, 400);
        picture.dispose();
        try {
          final png = await image.toByteData(format: ImageByteFormat.png);
          if (png == null || revision != _revision) return;
          data['png'] = base64Encode(png.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }
      await _channel.invokeMethod<void>('publish', data);
    } on PlatformException {
      // A launcher update can fail independently of the dashboard refresh.
    }
  }

  Future<void> finish() => _channel.invokeMethod<void>('finish');
}
