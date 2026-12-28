enum Metric {
  temperature('Temperature', 'temperature_c', '°'),
  outdoor('Outdoor temperature', 'outdoor_c', '°'),
  humidity('Humidity', 'humidity_pct', '%'),
  dew('Dew point', 'dew_point_c', '°'),
  pressure('Pressure', 'pressure_hpa', ' hPa'),
  trend('Pressure trend', 'pressure_change_hpa', ' hPa'),
  battery('Battery', 'battery_pct', '%'),
  voltage('Voltage', 'battery_v', ' V'),
  probability('Precipitation chance', 'precipitation_pct', '%'),
  precipitation('Precipitation', 'precipitation_mm', ' mm'),
  low('Forecast low', 'low_c', '°'),
  high('Forecast high', 'high_c', '°');

  const Metric(this.title, this.key, this.unit);
  final String title, key, unit;

  String format(num value) {
    final digits = switch (this) {
      Metric.voltage => 2,
      Metric.humidity || Metric.battery || Metric.probability => 0,
      _ => 1,
    };
    return '${value.toStringAsFixed(digits)}${unit == "°" ? " °C" : unit}';
  }
}

class Sample {
  Sample.fromJson(Map<String, dynamic> row)
    : measuredAt = DateTime.parse(row['measured_at']),
      receivedAt = DateTime.parse(row['received_at'] ?? row['measured_at']),
      dark = row['dark_mode'] == true,
      location = row['location_label'],
      intervalMinutes = row['interval_minutes'],
      isDay = row['is_day'],
      weatherCode = row['weather_code'],
      forecastAge = row['forecast_age_minutes'],
      _values = {
        for (final metric in Metric.values) metric: row[metric.key] as num?,
      };

  final DateTime measuredAt, receivedAt;
  final bool dark;
  final String? location;
  final int intervalMinutes;
  final bool? isDay;
  final int? weatherCode, forecastAge;
  final Map<Metric, num?> _values;
  num? operator [](Metric metric) => _values[metric];
}
