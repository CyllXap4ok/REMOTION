import 'package:flutter/material.dart';

import 'utils.dart';

class MetricInfo {
  final String key;
  final String label;
  final String unit;
  final Color color;
  final IconData icon;
  final String Function(num value) format;

  const MetricInfo(this.key, this.label, this.unit, this.color, this.icon, this.format);
}

final Map<String, MetricInfo> metricCatalog = {
  'cpu_load': MetricInfo('cpu_load', 'Загрузка процессора', '%', const Color(0xFF4C8DFF), Icons.memory,
      (v) => '${fmtNum(v)} %'),
  'cpu_temp': MetricInfo('cpu_temp', 'Температура процессора', '°C', const Color(0xFFFF7A45), Icons.thermostat,
      (v) => '${fmtNum(v)} °C'),
  'cpu_freq': MetricInfo('cpu_freq', 'Частота процессора', 'МГц', const Color(0xFF22C59B), Icons.speed,
      (v) => '${(v / 1000).toStringAsFixed(2)} ГГц'),
  'ram_pct': MetricInfo('ram_pct', 'Занятая память', '%', const Color(0xFF8B5CF6), Icons.developer_board,
      (v) => '${fmtNum(v)} %'),
  'ram_used': MetricInfo('ram_used', 'Занято ОЗУ', 'ГБ', const Color(0xFF8B5CF6), Icons.developer_board,
      (v) => '${v.toStringAsFixed(1)} ГБ'),
  'gpu_load': MetricInfo('gpu_load', 'Загрузка видеокарты', '%', const Color(0xFF22C59B), Icons.videogame_asset,
      (v) => '${fmtNum(v)} %'),
  'gpu_temp': MetricInfo('gpu_temp', 'Температура видеокарты', '°C', const Color(0xFFFF7A45), Icons.thermostat,
      (v) => '${fmtNum(v)} °C'),
  'gpu_mem': MetricInfo('gpu_mem', 'Видеопамять', 'МБ', const Color(0xFF8B5CF6), Icons.video_settings,
      (v) => '${fmtNum(v, 0)} МБ'),
  'gpu_power': MetricInfo('gpu_power', 'Потребление видеокарты', 'Вт', const Color(0xFFEAB308), Icons.bolt,
      (v) => '${fmtNum(v)} Вт'),
  'disk_read': MetricInfo('disk_read', 'Чтение с диска', 'МБ/с', const Color(0xFF4C8DFF), Icons.download,
      (v) => '${fmtNum(v, 2)} МБ/с'),
  'disk_write': MetricInfo('disk_write', 'Запись на диск', 'МБ/с', const Color(0xFFF04A6A), Icons.upload,
      (v) => '${fmtNum(v, 2)} МБ/с'),
  'net_down': MetricInfo('net_down', 'Скорость приёма', 'КБ/с', const Color(0xFF22C59B), Icons.south,
      (v) => fmtSpeed(v)),
  'net_up': MetricInfo('net_up', 'Скорость отдачи', 'КБ/с', const Color(0xFF4C8DFF), Icons.north,
      (v) => fmtSpeed(v)),
  'ping': MetricInfo('ping', 'Задержка', 'мс', const Color(0xFFEAB308), Icons.network_ping,
      (v) => '${fmtNum(v, 0)} мс'),
  'disk_max_pct': MetricInfo('disk_max_pct', 'Заполнение диска', '%', const Color(0xFFF04A6A), Icons.storage,
      (v) => '${fmtNum(v)} %'),
  'disk_free_min': MetricInfo('disk_free_min', 'Свободно на диске', '%', const Color(0xFF22C59B), Icons.storage,
      (v) => '${fmtNum(v)} %'),
};

const List<String> defaultTileMetrics = ['cpu_load', 'ram_pct'];