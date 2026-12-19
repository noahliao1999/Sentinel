import '../../core/format.dart';

const limitUpStatuses = ['观察中', '已封板', '开板', '已买入', '放弃'];

class LimitUpItem {
  LimitUpItem({
    required this.id,
    required this.code,
    required this.name,
    required this.boards,
    required this.sealAmount,
    required this.planPrice,
    required this.positionPct,
    required this.status,
    required this.note,
    required this.source,
    required this.createdAt,
  });

  final String id;
  final String code;
  final String name;
  final int boards;
  final double sealAmount; // 封单额，万元
  final double planPrice;
  final double positionPct;
  final String status;
  final String note;
  final String source;
  final String createdAt;

  bool get isDemo => source == 'demo';

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'boards': boards,
        'sealAmount': sealAmount,
        'planPrice': planPrice,
        'positionPct': positionPct,
        'status': status,
        'note': note,
        'source': source,
        'createdAt': createdAt,
      };

  factory LimitUpItem.fromJson(Map<String, dynamic> json) => LimitUpItem(
        id: json['id']?.toString() ?? '',
        code: json['code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        boards: asInt(json['boards']),
        sealAmount: asDouble(json['sealAmount']),
        planPrice: asDouble(json['planPrice']),
        positionPct: asDouble(json['positionPct']),
        status: json['status']?.toString() ?? '观察中',
        note: json['note']?.toString() ?? '',
        source: json['source']?.toString() ?? 'local',
        createdAt: json['createdAt']?.toString() ?? '',
      );

  LimitUpItem copyWith({
    String? code,
    String? name,
    int? boards,
    double? sealAmount,
    double? planPrice,
    double? positionPct,
    String? status,
    String? note,
    String? source,
    String? createdAt,
  }) =>
      LimitUpItem(
        id: id,
        code: code ?? this.code,
        name: name ?? this.name,
        boards: boards ?? this.boards,
        sealAmount: sealAmount ?? this.sealAmount,
        planPrice: planPrice ?? this.planPrice,
        positionPct: positionPct ?? this.positionPct,
        status: status ?? this.status,
        note: note ?? this.note,
        source: source ?? this.source,
        createdAt: createdAt ?? this.createdAt,
      );
}
