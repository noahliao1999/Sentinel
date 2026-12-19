import '../../core/format.dart';

/// 一条板块龙头记录。source=demo 表示内置示例，非实时行情。
class LeaderItem {
  LeaderItem({
    required this.id,
    required this.code,
    required this.name,
    required this.sector,
    required this.changePct,
    required this.reason,
    required this.note,
    required this.watched,
    required this.source,
    required this.updatedAt,
  });

  final String id;
  final String code;
  final String name;
  final String sector;
  final double changePct;
  final String reason;
  final String note;
  bool watched;
  final String source;
  final String updatedAt;

  bool get isDemo => source == 'demo';

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'sector': sector,
        'changePct': changePct,
        'reason': reason,
        'note': note,
        'watched': watched,
        'source': source,
        'updatedAt': updatedAt,
      };

  factory LeaderItem.fromJson(Map<String, dynamic> json) => LeaderItem(
        id: json['id']?.toString() ?? '',
        code: json['code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        sector: json['sector']?.toString() ?? '',
        changePct: asDouble(json['changePct']),
        reason: json['reason']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        watched: json['watched'] as bool? ?? false,
        source: json['source']?.toString() ?? 'local',
        updatedAt: json['updatedAt']?.toString() ?? '',
      );

  LeaderItem copyWith({
    String? code,
    String? name,
    String? sector,
    double? changePct,
    String? reason,
    String? note,
    bool? watched,
    String? source,
    String? updatedAt,
  }) =>
      LeaderItem(
        id: id,
        code: code ?? this.code,
        name: name ?? this.name,
        sector: sector ?? this.sector,
        changePct: changePct ?? this.changePct,
        reason: reason ?? this.reason,
        note: note ?? this.note,
        watched: watched ?? this.watched,
        source: source ?? this.source,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}
