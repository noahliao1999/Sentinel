import '../../core/format.dart';

class Position {
  Position({
    required this.code,
    required this.name,
    required this.shares,
    required this.costPrice,
    required this.lastPrice,
  });

  final String code;
  final String name;
  final int shares;
  final double costPrice;
  final double lastPrice;

  double get marketValue => shares * lastPrice;
  double get costValue => shares * costPrice;
  double get floatingPnl => marketValue - costValue;

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'shares': shares,
        'costPrice': costPrice,
        'lastPrice': lastPrice,
      };

  factory Position.fromJson(Map<String, dynamic> json) => Position(
        code: json['code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        shares: asInt(json['shares']),
        costPrice: asDouble(json['costPrice']),
        lastPrice: asDouble(json['lastPrice']),
      );
}

class TradeRecord {
  TradeRecord({
    required this.id,
    required this.type,
    required this.code,
    required this.name,
    required this.date,
    required this.price,
    required this.shares,
    required this.fee,
    required this.realizedPnl,
    required this.note,
  });

  final String id;
  final String type; // buy / sell
  final String code;
  final String name;
  final String date;
  final double price;
  final int shares;
  final double fee;
  final double realizedPnl;
  final String note;

  bool get isBuy => type == 'buy';

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'code': code,
        'name': name,
        'date': date,
        'price': price,
        'shares': shares,
        'fee': fee,
        'realizedPnl': realizedPnl,
        'note': note,
      };

  TradeRecord copyWith({double? realizedPnl}) => TradeRecord(
        id: id,
        type: type,
        code: code,
        name: name,
        date: date,
        price: price,
        shares: shares,
        fee: fee,
        realizedPnl: realizedPnl ?? this.realizedPnl,
        note: note,
      );

  factory TradeRecord.fromJson(Map<String, dynamic> json) => TradeRecord(
        id: json['id']?.toString() ?? '',
        type: json['type']?.toString() ?? 'buy',
        code: json['code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        date: dateLabel(json['date']),
        price: asDouble(json['price']),
        shares: asInt(json['shares']),
        fee: asDouble(json['fee']),
        realizedPnl: asDouble(json['realizedPnl']),
        note: json['note']?.toString() ?? '',
      );
}

class FundAccount {
  FundAccount({
    this.initialCash = 100000,
    this.cash = 100000,
    List<Position>? positions,
    List<TradeRecord>? trades,
  })  : positions = positions ?? <Position>[],
        trades = trades ?? <TradeRecord>[];

  double initialCash;
  double cash;
  List<Position> positions;
  List<TradeRecord> trades;

  double get marketValue =>
      positions.fold<double>(0, (sum, p) => sum + p.marketValue);
  double get costValue =>
      positions.fold<double>(0, (sum, p) => sum + p.costValue);
  double get floatingPnl => marketValue - costValue;
  double get realizedPnl =>
      trades.fold<double>(0, (sum, t) => sum + t.realizedPnl);
  double get totalAssets => cash + marketValue;
  double get totalReturnPct => initialCash == 0
      ? 0
      : (totalAssets - initialCash) / initialCash * 100;

  Map<String, dynamic> toJson() => {
        'initialCash': initialCash,
        'cash': cash,
        'positions': positions.map((p) => p.toJson()).toList(),
        'trades': trades.map((t) => t.toJson()).toList(),
      };

  factory FundAccount.fromJson(Map<String, dynamic> json) => FundAccount(
        initialCash: asDouble(json['initialCash'], 100000),
        cash: asDouble(json['cash'], 100000),
        positions: ((json['positions'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Position.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        trades: ((json['trades'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => TradeRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}
