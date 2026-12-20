import '../../core/api_client.dart';
import '../../core/format.dart';

double? _nullableDouble(dynamic v) => v == null ? null : asDouble(v);

/// 从日线衍生的真实市场数据（涨停/连板、板块龙头）。
/// 数据口径说明由后端返回，前端原样展示，不伪装成实时行情。
class MarketRepository {
  MarketRepository(this._api);

  final ApiClient _api;

  /// 本地已有的交易日列表（升序）。
  Future<List<String>> tradingDays() async {
    final data = await _api.get('/api/v1/analysis/market/days');
    return (data['days'] as List? ?? []).map((e) => e.toString()).toList();
  }

  Map<String, dynamic> _asMap(Object? data) =>
      data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

  Future<LimitUpSnapshot> limitUp({String? day, int limit = 60}) async {
    final data = await _api.get('/api/v1/analysis/market/limitup', query: {
      if (day != null) 'day': day,
      'limit': '$limit',
    });
    return LimitUpSnapshot.fromJson(_asMap(data));
  }

  Future<LeadersSnapshot> leaders({String? day, int limit = 40}) async {
    final data = await _api.get('/api/v1/analysis/market/leaders', query: {
      if (day != null) 'day': day,
      'limit': '$limit',
    });
    return LeadersSnapshot.fromJson(_asMap(data));
  }

  /// 市场情绪周期（涨停/跌停/炸板率/昨涨停溢价/连板梯队/择时状态）。
  Future<SentimentSnapshot> sentiment({String? day, int recent = 10}) async {
    final data = await _api.get('/api/v1/analysis/market/sentiment', query: {
      if (day != null) 'day': day,
      'recent': '$recent',
    });
    return SentimentSnapshot.fromJson(_asMap(data));
  }

  /// 打板四池：涨停板 / 涨停炸板 / 跌停板 / 跌停炸板。
  /// 近期交易日优先东财榜单（含连板数、开板/回封次数、封板时间、封单额）；
  /// 历史日期或网络失败退回本地日线近似（fromEastmoney=false）。
  Future<LimitPoolsSnapshot> limitPools({String? day, bool refresh = false}) async {
    final data = await _api.get('/api/v1/analysis/market/limitpools', query: {
      if (day != null) 'day': day,
      if (refresh) 'refresh': 'true',
    });
    return LimitPoolsSnapshot.fromJson(_asMap(data));
  }

  /// 昨日涨停今日追踪：上一交易日涨停板在目标日的表现与历史序列。
  Future<LimitUpTrackSnapshot> limitUpTrack(
      {String? day, int history = 10, bool refresh = false}) async {
    final data = await _api.get('/api/v1/analysis/market/limitup-track', query: {
      if (day != null) 'day': day,
      'history': '$history',
      if (refresh) 'refresh': 'true',
    });
    return LimitUpTrackSnapshot.fromJson(_asMap(data));
  }

  /// 明日打板预演计划：所选交易日涨停池在下一交易日的条件化操作预案。
  /// 传 code 时只返回该股计划（plan 字段），按需取单只。
  Future<LimitUpPlaybookSnapshot> limitUpPlaybook(
      {String? day, String? code, bool refresh = false}) async {
    final data =
        await _api.get('/api/v1/analysis/market/limitup-playbook', query: {
      if (day != null) 'day': day,
      if (code != null && code.isNotEmpty) 'code': code,
      if (refresh) 'refresh': 'true',
    });
    return LimitUpPlaybookSnapshot.fromJson(_asMap(data));
  }

  /// 预演规则验证：回看最近 window 个交易日，检验预演标签在次日的真实表现。
  Future<LimitUpReviewSnapshot> limitUpReview(
      {String? day, int window = 20, bool refresh = false}) async {
    final data =
        await _api.get('/api/v1/analysis/market/limitup-review', query: {
      if (day != null) 'day': day,
      'window': '$window',
      if (refresh) 'refresh': 'true',
    });
    return LimitUpReviewSnapshot.fromJson(_asMap(data));
  }

  /// 个股详情：近期真实日线 + 统计 + 次日涨停经验概率。
  Future<StockDetail> stockDetail(String code,
      {String? day, int lookback = 420, int bars = 30}) async {
    final data = await _api.get('/api/v1/analysis/stock/detail', query: {
      'code': code,
      if (day != null) 'day': day,
      'lookback': '$lookback',
      'bars': '$bars',
    });
    return StockDetail.fromJson(_asMap(data));
  }

  /// 次日涨幅分布：可按资金/技术/情绪维度单选或多选组合同档重算。
  /// scope=stock 默认按该股自身历史同状态样本；market 为同状态全市场基准。
  Future<ReturnDistribution> returnDistribution(String code, String day,
      {List<String> dimensions = const [], int lookback = 420,
      String scope = 'stock'}) async {
    final dims = dimensions.where((d) => d.isNotEmpty).toList();
    final data = await _api.get('/api/v1/analysis/stock/return-distribution', query: {
      'code': code,
      'day': day,
      if (dims.isEmpty)
        'dimension': 'all'
      else
        'dimensions': dims.join(','),
      'lookback': '$lookback',
      'scope': scope,
    });
    return ReturnDistribution.fromJson(_asMap(data));
  }

  /// 大盘宏观快照：指数与量能、资金流向、情绪结构、消息与政策。
  Future<MacroSnapshot> macroSnapshot({String? day, bool news = true}) async {
    final data = await _api.get('/api/v1/analysis/market/macro', query: {
      if (day != null && day.isNotEmpty) 'day': day,
      'news': '$news',
    });
    return MacroSnapshot.fromJson(_asMap(data));
  }

  /// 大盘情绪独立解读（不带个股）：由模型结合市场温度与全部宏观维度分析。
  Future<AiReview> macroReview({String? day}) =>
      aiReview('', day: day, focus: 'macro');

  /// 大模型研判：把详情页的本地真实统计交给用户自配模型分析。
  /// focus=macro 时由模型从宏观角度解读大盘环境与消息面。
  Future<AiReview> aiReview(String code,
      {String? day, List<String> dimensions = const [], String focus = 'stock'}) async {
    final data = await _api.post(
      '/api/v1/analysis/stock/ai-review',
      body: {
        'code': code,
        if (day != null && day.isNotEmpty) 'day': day,
        'dimensions': dimensions.where((d) => d.isNotEmpty).toList(),
        'focus': focus,
      },
      timeout: const Duration(seconds: 120),
    );
    return AiReview.fromJson(_asMap(data));
  }

  Future<LlmConfig> llmConfig() async =>
      LlmConfig.fromJson(_asMap(await _api.get('/api/v1/config/llm')));

  Future<LlmConfig> saveLlmConfig({
    required String baseUrl,
    required String model,
    String apiKey = '',
  }) async =>
      LlmConfig.fromJson(_asMap(await _api.put('/api/v1/config/llm', body: {
        'base_url': baseUrl,
        'model': model,
        'api_key': apiKey,
      })));

  Future<void> clearLlmConfig() async =>
      await _api.delete('/api/v1/config/llm');
}

/// 次日涨幅分布（上涨/下跌分区，各含阶段档位），可按维度单选或多选组合重算。
class ReturnDistribution {
  ReturnDistribution({
    required this.available,
    required this.code,
    required this.date,
    required this.dimensions,
    required this.dimensionLabel,
    required this.featureLabel,
    required this.featureValue,
    required this.features,
    required this.samples,
    required this.totalSamples,
    required this.shrunk,
    required this.relaxed,
    required this.buckets,
    required this.up,
    required this.down,
    required this.note,
    this.ciLowPct,
    this.ciHighPct,
    this.contextLabel = '',
    this.scopeLabel = '',
    this.stockSamples = 0,
    this.smoothed = false,
  });

  final bool available;
  final String code;
  final String date;
  final List<String> dimensions;
  final String dimensionLabel;
  final String contextLabel;
  final String scopeLabel;
  final int stockSamples;
  final bool smoothed;
  final String featureLabel;
  final String featureValue;
  final List<ReturnFeature> features;
  final int samples;
  final int totalSamples;
  final bool shrunk;
  final int relaxed;
  final List<ReturnBucket> buckets;
  final ReturnSide? up;
  final ReturnSide? down;
  final String note;
  final double? ciLowPct;
  final double? ciHighPct;

  factory ReturnDistribution.fromJson(Map<String, dynamic> json) {
    final feat = json['feature'] is Map
        ? Map<String, dynamic>.from(json['feature'] as Map)
        : <String, dynamic>{};
    ReturnSide? side(String key) {
      final v = json[key];
      if (v is! Map) return null;
      final m = Map<String, dynamic>.from(v);
      return ReturnSide.fromJson(m);
    }

    return ReturnDistribution(
      available: json['available'] == true,
      code: json['code']?.toString() ?? '',
      date: json['date']?.toString() ?? '',
      dimensions: ((json['dimensions'] as List?) ?? [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      dimensionLabel: json['dimension_label']?.toString() ?? '',
      contextLabel: json['context_label']?.toString() ?? '',
      scopeLabel: json['scope_label']?.toString() ?? '',
      stockSamples: asInt(json['stock_samples']),
      smoothed: json['smoothed'] == true,
      featureLabel: feat['label']?.toString() ?? '',
      featureValue: feat['value']?.toString() ?? '',
      features: ((json['features'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => ReturnFeature.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      samples: asInt(json['samples']),
      totalSamples: asInt(json['total_samples']),
      shrunk: json['shrunk'] == true,
      relaxed: asInt(json['relaxed']),
      buckets: ((json['buckets'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => ReturnBucket.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      up: side('up'),
      down: side('down'),
      note: json['note']?.toString() ?? '',
      ciLowPct: json['ci_low_pct'] == null ? null : asDouble(json['ci_low_pct']),
      ciHighPct: json['ci_high_pct'] == null ? null : asDouble(json['ci_high_pct']),
    );
  }
}

/// 大模型研判结果：模型原文 + 使用的模型名。
class AiReview {
  AiReview({
    required this.available,
    required this.content,
    required this.model,
    required this.date,
    required this.note,
    this.focus = 'stock',
  });

  final bool available;
  final String content;
  final String model;
  final String date;
  final String note;
  final String focus;

  factory AiReview.fromJson(Map<String, dynamic> json) => AiReview(
        available: json['available'] == true,
        content: json['content']?.toString() ?? '',
        model: json['model']?.toString() ?? '',
        date: json['date']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        focus: json['focus']?.toString() ?? 'stock',
      );
}

/// 大盘宏观快照：指数与量能、资金流向、情绪结构、消息与政策。
/// 每个维度带 available，接口失败或未披露时前端只显示 note，不编造数值。
class MacroSnapshot {
  MacroSnapshot({
    required this.date,
    required this.indices,
    required this.funds,
    required this.emotion,
    required this.news,
    required this.dimensions,
    required this.note,
    required this.overseas,
    required this.fedNews,
    required this.temperature,
  });

  final String date;
  final MacroIndices indices;
  final MacroFunds funds;
  final MacroEmotion emotion;
  final MacroNews news;
  final Map<String, bool> dimensions;
  final String note;
  final MacroOverseas overseas;
  final MacroFedNews fedNews;
  final MarketTemperature temperature;

  factory MacroSnapshot.fromJson(Map<String, dynamic> json) {
    final idx = json['indices'] is Map ? Map<String, dynamic>.from(json['indices']) : <String, dynamic>{};
    final funds = json['funds'] is Map ? Map<String, dynamic>.from(json['funds']) : <String, dynamic>{};
    final emo = json['emotion'] is Map ? Map<String, dynamic>.from(json['emotion']) : <String, dynamic>{};
    final news = json['news'] is Map ? Map<String, dynamic>.from(json['news']) : <String, dynamic>{};
    final dims = json['dimensions'] is Map ? Map<String, dynamic>.from(json['dimensions']) : <String, dynamic>{};
    final ov = json['overseas'] is Map ? Map<String, dynamic>.from(json['overseas']) : <String, dynamic>{};
    final fed = json['fed_news'] is Map ? Map<String, dynamic>.from(json['fed_news']) : <String, dynamic>{};
    final temp = json['temperature'] is Map
        ? Map<String, dynamic>.from(json['temperature'])
        : <String, dynamic>{};
    return MacroSnapshot(
      date: json['date']?.toString() ?? '',
      indices: MacroIndices.fromJson(idx),
      funds: MacroFunds.fromJson(funds),
      emotion: MacroEmotion.fromJson(emo),
      news: MacroNews.fromJson(news),
      dimensions: dims.map((k, v) => MapEntry(k.toString(), v == true)),
      note: json['note']?.toString() ?? '',
      overseas: MacroOverseas.fromJson(ov),
      fedNews: MacroFedNews.fromJson(fed),
      temperature: temp.isEmpty
          ? MarketTemperature.unavailable()
          : MarketTemperature.fromJson(temp),
    );
  }
}

/// 市场温度：0-100 八维度加权刻度 + 四档定性 + 最近交易日序列。
/// 全部按目标日及之前数据计算；单项不可用时按可用维度权重归一，不编造数值。
class MarketTemperature {
  MarketTemperature({
    required this.available,
    required this.date,
    required this.score,
    required this.grade,
    required this.gradeKey,
    required this.summary,
    required this.change,
    required this.dimensions,
    required this.weightsCovered,
    required this.history,
    required this.rule,
    required this.note,
  });

  final bool available;
  final String date;
  final double? score;
  final String grade;
  final String gradeKey;
  final String summary;
  final double? change;
  final List<TemperatureDim> dimensions;
  final int weightsCovered;
  final List<TemperaturePoint> history;
  final String rule;
  final String note;

  factory MarketTemperature.unavailable() => MarketTemperature(
        available: false,
        date: '',
        score: null,
        grade: '',
        gradeKey: '',
        summary: '',
        change: null,
        dimensions: const [],
        weightsCovered: 0,
        history: const [],
        rule: '',
        note: '',
      );

  factory MarketTemperature.fromJson(Map<String, dynamic> json) => MarketTemperature(
        available: json['available'] == true,
        date: json['date']?.toString() ?? '',
        score: asDouble(json['score']),
        grade: json['grade']?.toString() ?? '',
        gradeKey: json['grade_key']?.toString() ?? '',
        summary: json['summary']?.toString() ?? '',
        change: asDouble(json['change']),
        dimensions: ((json['dimensions'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => TemperatureDim.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        weightsCovered: asInt(json['weights_covered']),
        history: ((json['history'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => TemperaturePoint.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        rule: json['rule']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
      );
}

/// 温度的一个分项：权重、得分、读数与规则说明。
class TemperatureDim {
  TemperatureDim({
    required this.key,
    required this.name,
    required this.weight,
    required this.score,
    required this.available,
    required this.value,
    required this.desc,
    required this.level,
    required this.levelKey,
  });

  final String key;
  final String name;
  final int weight;
  final double? score;
  final bool available;
  final String value;
  final String desc;
  final String level;
  final String levelKey;

  factory TemperatureDim.fromJson(Map<String, dynamic> json) => TemperatureDim(
        key: json['key']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        weight: asInt(json['weight']),
        score: asDouble(json['score']),
        available: json['available'] == true,
        value: json['value']?.toString() ?? '',
        desc: json['desc']?.toString() ?? '',
        level: json['level']?.toString() ?? '—',
        levelKey: json['level_key']?.toString() ?? 'na',
      );
}

/// 温度历史序列中的一天。
class TemperaturePoint {
  TemperaturePoint({
    required this.day,
    required this.score,
    required this.grade,
    required this.gradeKey,
  });

  final String day;
  final double? score;
  final String grade;
  final String gradeKey;

  factory TemperaturePoint.fromJson(Map<String, dynamic> json) => TemperaturePoint(
        day: json['day']?.toString() ?? '',
        score: asDouble(json['score']),
        grade: json['grade']?.toString() ?? '',
        gradeKey: json['grade_key']?.toString() ?? '',
      );
}

/// 海外市场与美联储：美元指数/恒生/美股三大涨跌幅 + 美债收益率与日变动。
class MacroOverseas {
  MacroOverseas({
    required this.available,
    required this.indices,
    required this.treasury,
    required this.note,
  });

  final bool available;
  final List<MacroIndexItem> indices;
  final MacroTreasury treasury;
  final String note;

  factory MacroOverseas.fromJson(Map<String, dynamic> json) => MacroOverseas(
        available: json['available'] == true,
        indices: ((json['indices'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => MacroIndexItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        treasury: MacroTreasury.fromJson(
            json['treasury'] is Map ? Map<String, dynamic>.from(json['treasury']) : <String, dynamic>{}),
        note: json['note']?.toString() ?? '',
      );
}

class MacroTreasury {
  MacroTreasury({
    required this.available,
    required this.yields,
    required this.spread10y2y,
    required this.cnUs10ySpread,
    required this.note,
  });

  final bool available;
  final List<MacroYield> yields;
  final double? spread10y2y;
  final double? cnUs10ySpread;
  final String note;

  factory MacroTreasury.fromJson(Map<String, dynamic> json) => MacroTreasury(
        available: json['available'] == true,
        yields: ((json['yields'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => MacroYield.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        spread10y2y: asDouble(json['spread_10y_2y']),
        cnUs10ySpread: asDouble(json['cn_us_10y_spread']),
        note: json['note']?.toString() ?? '',
      );
}

class MacroYield {
  MacroYield({required this.term, required this.yieldPct, required this.changeBp});
  final String term;
  final double? yieldPct;
  final double? changeBp;

  factory MacroYield.fromJson(Map<String, dynamic> json) => MacroYield(
        term: json['期限']?.toString() ?? '',
        yieldPct: asDouble(json['收益率%']),
        changeBp: asDouble(json['变动bp']),
      );
}

/// 美联储与海外要闻；latest_event 为按新闻标题识别的最近政策动向。
class MacroFedNews {
  MacroFedNews({
    required this.available,
    required this.items,
    required this.event,
    required this.note,
  });

  final bool available;
  final List<MacroNewsItem> items;
  final MacroFedEvent? event;
  final String note;

  factory MacroFedNews.fromJson(Map<String, dynamic> json) => MacroFedNews(
        available: json['available'] == true,
        items: ((json['items'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => MacroNewsItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        event: json['latest_event'] is Map
            ? MacroFedEvent.fromJson(Map<String, dynamic>.from(json['latest_event']))
            : null,
        note: json['note']?.toString() ?? '',
      );
}

class MacroFedEvent {
  MacroFedEvent({required this.stance, required this.title, required this.time});
  final String stance, title, time;

  factory MacroFedEvent.fromJson(Map<String, dynamic> json) => MacroFedEvent(
        stance: json['stance']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        time: json['time']?.toString() ?? '',
      );
}

class MacroIndices {
  MacroIndices({
    required this.available,
    required this.items,
    required this.volume,
    required this.note,
  });

  final bool available;
  final List<MacroIndexItem> items;
  final MacroVolume volume;
  final String note;

  factory MacroIndices.fromJson(Map<String, dynamic> json) => MacroIndices(
        available: json['available'] == true,
        items: ((json['indices'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => MacroIndexItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        volume: MacroVolume.fromJson(
            json['volume'] is Map ? Map<String, dynamic>.from(json['volume']) : <String, dynamic>{}),
        note: json['note']?.toString() ?? '',
      );
}

class MacroIndexItem {
  MacroIndexItem({required this.name, required this.close, required this.pct, required this.amountYi});
  final String name;
  final double? close;
  final double? pct;
  final double? amountYi;

  factory MacroIndexItem.fromJson(Map<String, dynamic> json) => MacroIndexItem(
        name: json['名称']?.toString() ?? '',
        close: asDouble(json['收盘']),
        pct: asDouble(json['涨跌幅%']),
        amountYi: asDouble(json['成交额亿元']),
      );
}

class MacroVolume {
  MacroVolume({required this.totalYi, required this.changePct});
  final double? totalYi;
  final double? changePct;

  factory MacroVolume.fromJson(Map<String, dynamic> json) => MacroVolume(
        totalYi: asDouble(json['两市成交额亿元']),
        changePct: asDouble(json['量能环比%']),
      );
}

class MacroFunds {
  MacroFunds({
    required this.available,
    required this.mainFlow,
    required this.northbound,
    required this.margin,
    required this.note,
  });

  final bool available;
  final MacroMainFlow? mainFlow;
  final MacroDegraded northbound;
  final MacroDegraded margin;
  final String note;

  factory MacroFunds.fromJson(Map<String, dynamic> json) => MacroFunds(
        available: json['available'] == true,
        mainFlow: json['main_flow'] is Map
            ? MacroMainFlow.fromJson(Map<String, dynamic>.from(json['main_flow']))
            : null,
        northbound: MacroDegraded.fromJson(
            json['northbound'] is Map ? Map<String, dynamic>.from(json['northbound']) : <String, dynamic>{}),
        margin: MacroDegraded.fromJson(
            json['margin'] is Map ? Map<String, dynamic>.from(json['margin']) : <String, dynamic>{}),
        note: json['note']?.toString() ?? '',
      );
}

class MacroMainFlow {
  MacroMainFlow({required this.netYi, required this.netPct});
  final double? netYi;
  final double? netPct;

  factory MacroMainFlow.fromJson(Map<String, dynamic> json) => MacroMainFlow(
        netYi: asDouble(json['主力净流入亿元']),
        netPct: asDouble(json['主力净占比%']),
      );
}

class MacroDegraded {
  MacroDegraded({required this.available, required this.note});
  final bool available;
  final String note;

  factory MacroDegraded.fromJson(Map<String, dynamic> json) => MacroDegraded(
        available: json['available'] == true,
        note: json['note']?.toString() ?? '',
      );
}

class MacroEmotion {
  MacroEmotion({
    required this.available,
    required this.limitUp,
    required this.limitDown,
    required this.sealedUp,
    required this.broken,
    required this.brokenRate,
    required this.maxBoard,
    required this.breadthPct,
    required this.premiumPct,
    required this.regime,
    required this.regimeNote,
    required this.note,
  });

  final bool available;
  final int limitUp, limitDown, sealedUp, broken, maxBoard;
  final double? brokenRate, breadthPct, premiumPct;
  final String regime, regimeNote, note;

  factory MacroEmotion.fromJson(Map<String, dynamic> json) => MacroEmotion(
        available: json['available'] == true,
        limitUp: asInt(json['涨停家数']),
        limitDown: asInt(json['跌停家数']),
        sealedUp: asInt(json['封板家数']),
        broken: asInt(json['炸板数']),
        brokenRate: asDouble(json['炸板率%']),
        maxBoard: asInt(json['连板高度']),
        breadthPct: asDouble(json['市场宽度%']),
        premiumPct: asDouble(json['昨日涨停溢价%']),
        regime: json['择时状态']?.toString() ?? '',
        regimeNote: json['regime_note']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
      );
}

class MacroNews {
  MacroNews({required this.available, required this.items, required this.note});
  final bool available;
  final List<MacroNewsItem> items;
  final String note;

  factory MacroNews.fromJson(Map<String, dynamic> json) => MacroNews(
        available: json['available'] == true,
        items: ((json['items'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => MacroNewsItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        note: json['note']?.toString() ?? '',
      );
}

class MacroNewsItem {
  MacroNewsItem({required this.time, required this.title, required this.summary, required this.source});
  final String time, title, summary, source;

  factory MacroNewsItem.fromJson(Map<String, dynamic> json) => MacroNewsItem(
        time: json['时间']?.toString() ?? json['time']?.toString() ?? '',
        title: json['标题']?.toString() ?? json['title']?.toString() ?? '',
        summary: json['摘要']?.toString() ?? json['summary']?.toString() ?? '',
        source: json['来源']?.toString() ?? json['source']?.toString() ?? '',
      );
}

/// 本机大模型配置（密钥只返回是否已设置）。
class LlmConfig {
  LlmConfig({
    required this.baseUrl,
    required this.model,
    required this.apiKeySet,
    required this.configured,
  });

  final String baseUrl;
  final String model;
  final bool apiKeySet;
  final bool configured;

  factory LlmConfig.fromJson(Map<String, dynamic> json) => LlmConfig(
        baseUrl: json['base_url']?.toString() ?? '',
        model: json['model']?.toString() ?? '',
        apiKeySet: json['api_key_set'] == true,
        configured: json['configured'] == true,
      );
}

/// 上涨或下跌一侧：总概率 + 基准 + 各阶段档位。
class ReturnSide {
  ReturnSide({
    required this.probPct,
    required this.basePct,
    required this.buckets,
  });

  final double probPct;
  final double basePct;
  final List<ReturnBucket> buckets;

  factory ReturnSide.fromJson(Map<String, dynamic> json) => ReturnSide(
        probPct: asDouble(json['prob_pct']),
        basePct: asDouble(json['base_pct']),
        buckets: ((json['buckets'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => ReturnBucket.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// 维度组合中的一个维度：名称/标签/该股特征值。
class ReturnFeature {
  ReturnFeature({
    required this.dim,
    required this.name,
    required this.label,
    required this.value,
  });

  final String dim;
  final String name;
  final String label;
  final String value;

  factory ReturnFeature.fromJson(Map<String, dynamic> json) => ReturnFeature(
        dim: json['dim']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        value: json['value']?.toString() ?? '',
      );
}

class ReturnBucket {
  ReturnBucket({
    required this.label,
    required this.probPct,
    required this.basePct,
    required this.samples,
  });

  final String label;
  final double probPct;
  final double basePct;
  final int samples;

  factory ReturnBucket.fromJson(Map<String, dynamic> json) => ReturnBucket(
        label: json['label']?.toString() ?? '',
        probPct: asDouble(json['prob_pct']),
        basePct: asDouble(json['base_pct']),
        samples: asInt(json['samples']),
      );
}

/// 个股详情（对应后端 /analysis/stock/detail）。
/// 全部来自本地真实日线，概率为历史经验频率、非预测。
class StockDetail {
  StockDetail({
    required this.code,
    required this.date,
    required this.available,
    required this.note,
    this.name = '',
    this.industry = '',
    this.quote,
    this.bars = const [],
    this.odds,
    this.factors,
    this.poolDetail,
    required this.stats,
  });

  final String code;
  final String date;
  final bool available;
  final String note;
  final String name;
  final String industry;
  final StockQuote? quote;
  final List<StockBar> bars;
  final NextLimitOdds? odds;
  final StockFactors? factors;
  final PoolDetail? poolDetail;
  final Map<String, dynamic> stats;

  factory StockDetail.fromJson(Map<String, dynamic> json) => StockDetail(
        code: json['code']?.toString() ?? '',
        date: dateLabel(json['date']),
        available: json['available'] == true,
        note: json['note']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        quote: json['quote'] == null
            ? null
            : StockQuote.fromJson(Map<String, dynamic>.from(json['quote'] as Map)),
        bars: ((json['bars'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => StockBar.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        odds: json['odds'] == null
            ? null
            : NextLimitOdds.fromJson(Map<String, dynamic>.from(json['odds'] as Map)),
        factors: json['factors'] == null
            ? null
            : StockFactors.fromJson(Map<String, dynamic>.from(json['factors'] as Map)),
        poolDetail: json['pool_detail'] == null
            ? null
            : PoolDetail.fromJson(Map<String, dynamic>.from(json['pool_detail'] as Map)),
        stats: json['stats'] is Map
            ? Map<String, dynamic>.from(json['stats'] as Map)
            : <String, dynamic>{},
      );
}

class StockQuote {
  StockQuote({
    this.close,
    this.pctChg,
    this.amountWan,
    this.volRatio,
    this.boards = 0,
    this.oneWord = false,
    this.tWord = false,
    this.sealedUp = false,
  });

  final double? close;
  final double? pctChg;
  final double? amountWan;
  final double? volRatio;
  final int boards;
  final bool oneWord;
  final bool tWord;
  final bool sealedUp;

  factory StockQuote.fromJson(Map<String, dynamic> json) => StockQuote(
        close: json['close'] == null ? null : asDouble(json['close']),
        pctChg: json['pct_chg'] == null ? null : asDouble(json['pct_chg']),
        amountWan: json['amount_wan'] == null ? null : asDouble(json['amount_wan']),
        volRatio: json['vol_ratio'] == null ? null : asDouble(json['vol_ratio']),
        boards: asInt(json['boards']),
        oneWord: json['one_word'] == true,
        tWord: json['t_word'] == true,
        sealedUp: json['sealed_up'] == true,
      );
}

/// 个股在目标日打板四池榜单中的细节字段（列表页已移除，统一在详情页展示）。
/// 来自东财盘后榜单；历史日期为本地日线近似，部分字段为空。
class PoolDetail {
  PoolDetail({
    required this.available,
    required this.pool,
    required this.note,
    this.firstTime = '',
    this.lastTime = '',
    this.fundWan,
    this.fundRatioPct,
    this.floatMvYi,
    this.amountWan,
    this.stat = '',
    this.turnoverRate,
    this.openTimes,
    this.boards,
    this.days,
    this.source = '',
  });

  final bool available;
  final String pool;
  final String note;
  final String firstTime;
  final String lastTime;
  final double? fundWan;
  final double? fundRatioPct;
  final double? floatMvYi;
  final double? amountWan;
  final String stat;
  final double? turnoverRate;
  final int? openTimes;
  final int? boards;
  final int? days;
  final String source;

  factory PoolDetail.fromJson(Map<String, dynamic> json) => PoolDetail(
        available: json['available'] == true,
        pool: json['pool']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        firstTime: json['first_time']?.toString() ?? '',
        lastTime: json['last_time']?.toString() ?? '',
        fundWan: json['fund_wan'] == null ? null : asDouble(json['fund_wan']),
        fundRatioPct: json['fund_ratio_pct'] == null
            ? null
            : asDouble(json['fund_ratio_pct']),
        floatMvYi:
            json['float_mv_yi'] == null ? null : asDouble(json['float_mv_yi']),
        amountWan: json['amount_wan'] == null ? null : asDouble(json['amount_wan']),
        stat: json['stat']?.toString() ?? '',
        turnoverRate:
            json['turnover_rate'] == null ? null : asDouble(json['turnover_rate']),
        openTimes: json['open_times'] == null ? null : asInt(json['open_times']),
        boards: json['boards'] == null ? null : asInt(json['boards']),
        days: json['days'] == null ? null : asInt(json['days']),
        source: json['source']?.toString() ?? '',
      );
}

class StockBar {
  StockBar({
    required this.day,
    this.open,
    this.high,
    this.low,
    this.close,
    this.pctChg,
    this.amountWan,
    this.volRatio,
    this.boards = 0,
    this.state = '',
    this.oneWord = false,
    this.tWord = false,
  });

  final String day;
  final double? open;
  final double? high;
  final double? low;
  final double? close;
  final double? pctChg;
  final double? amountWan;
  final double? volRatio;
  final int boards;
  final String state;
  final bool oneWord;
  final bool tWord;

  factory StockBar.fromJson(Map<String, dynamic> json) => StockBar(
        day: dateLabel(json['day']),
        open: json['open'] == null ? null : asDouble(json['open']),
        high: json['high'] == null ? null : asDouble(json['high']),
        low: json['low'] == null ? null : asDouble(json['low']),
        close: json['close'] == null ? null : asDouble(json['close']),
        pctChg: json['pct_chg'] == null ? null : asDouble(json['pct_chg']),
        amountWan: json['amount_wan'] == null ? null : asDouble(json['amount_wan']),
        volRatio: json['vol_ratio'] == null ? null : asDouble(json['vol_ratio']),
        boards: asInt(json['boards']),
        state: json['state']?.toString() ?? '',
        oneWord: json['one_word'] == true,
        tWord: json['t_word'] == true,
      );
}

/// 次日涨停经验概率（分层统计 + 贝叶斯平滑 + Wilson 区间）。
class NextLimitOdds {
  NextLimitOdds({
    required this.available,
    this.probPct,
    this.rawRatePct,
    this.baseRatePct,
    this.sampleCount = 0,
    this.totalSamples = 0,
    this.level = '',
    this.ciLowPct,
    this.ciHighPct,
    this.sampleWarning = false,
    this.factors = const [],
    this.features = const {},
    this.note = '',
  });

  final bool available;
  final double? probPct;
  final double? rawRatePct;
  final double? baseRatePct;
  final int sampleCount;
  final int totalSamples;
  final String level;
  final double? ciLowPct;
  final double? ciHighPct;
  final bool sampleWarning;
  final List<OddsFactor> factors;
  final Map<String, dynamic> features;
  final String note;

  factory NextLimitOdds.fromJson(Map<String, dynamic> json) => NextLimitOdds(
        available: json['available'] == true,
        probPct: json['prob_pct'] == null ? null : asDouble(json['prob_pct']),
        rawRatePct: json['raw_rate_pct'] == null ? null : asDouble(json['raw_rate_pct']),
        baseRatePct: json['base_rate_pct'] == null ? null : asDouble(json['base_rate_pct']),
        sampleCount: asInt(json['sample_count']),
        totalSamples: asInt(json['total_samples']),
        level: json['level']?.toString() ?? '',
        ciLowPct: json['ci_low_pct'] == null ? null : asDouble(json['ci_low_pct']),
        ciHighPct: json['ci_high_pct'] == null ? null : asDouble(json['ci_high_pct']),
        sampleWarning: json['sample_warning'] == true,
        factors: ((json['factors'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => OddsFactor.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        features: json['features'] is Map
            ? Map<String, dynamic>.from(json['features'] as Map)
            : <String, dynamic>{},
        note: json['note']?.toString() ?? '',
      );
}

class OddsFactor {
  OddsFactor({
    required this.name,
    required this.value,
    required this.samples,
    required this.ratePct,
  });

  final String name;
  final String value;
  final int samples;
  final double ratePct;

  factory OddsFactor.fromJson(Map<String, dynamic> json) => OddsFactor(
        name: json['name']?.toString() ?? '',
        value: json['value']?.toString() ?? '',
        samples: asInt(json['samples']),
        ratePct: asDouble(json['rate_pct']),
      );
}

/// 个股三维研判（资金面 / 技术面 / 情绪面），对应后端 factors。
/// 分数为 0-100 相对刻度，50 中性，仅作参考。
class StockFactors {
  StockFactors({
    required this.available,
    this.overall,
    this.overallLevel = '',
    this.dimensions = const [],
    this.note = '',
  });

  final bool available;
  final double? overall;
  final String overallLevel;
  final List<FactorDimension> dimensions;
  final String note;

  factory StockFactors.fromJson(Map<String, dynamic> json) => StockFactors(
        available: json['available'] == true,
        overall: json['overall'] == null ? null : asDouble(json['overall']),
        overallLevel: json['overall_level']?.toString() ?? '',
        dimensions: ((json['dimensions'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => FactorDimension.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        note: json['note']?.toString() ?? '',
      );
}

/// 单个维度（资金面/技术面/情绪面）及其分项。
class FactorDimension {
  FactorDimension({
    required this.name,
    this.score,
    this.level = '',
    this.items = const [],
    this.note = '',
  });

  final String name;
  final double? score;
  final String level;
  final List<FactorItem> items;
  final String note;

  factory FactorDimension.fromJson(Map<String, dynamic> json) => FactorDimension(
        name: json['name']?.toString() ?? '',
        score: json['score'] == null ? null : asDouble(json['score']),
        level: json['level']?.toString() ?? '',
        items: ((json['items'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => FactorItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        note: json['note']?.toString() ?? '',
      );
}

/// 维度下的一个分项指标。
class FactorItem {
  FactorItem({
    required this.name,
    this.value = '',
    this.score,
    this.desc = '',
  });

  final String name;
  final String value;
  final double? score;
  final String desc;

  factory FactorItem.fromJson(Map<String, dynamic> json) => FactorItem(
        name: json['name']?.toString() ?? '',
        value: json['value']?.toString() ?? '',
        score: json['score'] == null ? null : asDouble(json['score']),
        desc: json['desc']?.toString() ?? '',
      );
}

/// 单日情绪快照（用于最近 N 天表）。
class SentimentDay {
  SentimentDay({
    required this.day,
    required this.limitUp,
    required this.sealedUp,
    required this.brokenRate,
    required this.premiumPct,
    required this.breadthPct,
  });

  final String day;
  final int limitUp;
  final int sealedUp;
  final double brokenRate;
  final double? premiumPct;
  final double breadthPct;

  factory SentimentDay.fromJson(Map<String, dynamic> json) => SentimentDay(
        day: dateLabel(json['day']),
        limitUp: asInt(json['limit_up']),
        sealedUp: asInt(json['sealed_up']),
        brokenRate: asDouble(json['broken_rate']),
        premiumPct: json['premium_pct'] == null
            ? null
            : asDouble(json['premium_pct']),
        breadthPct: asDouble(json['breadth_pct']),
      );
}

/// 市场情绪周期与择时状态（与后端 /analysis/market/sentiment 对应）。
class SentimentSnapshot {
  SentimentSnapshot({
    required this.date,
    required this.note,
    required this.limitUp,
    required this.sealedUp,
    required this.limitDown,
    required this.sealedDown,
    required this.brokenRate,
    required this.premiumPct,
    required this.breadthPct,
    required this.maxBoard,
    required this.boardDist,
    required this.regime,
    required this.maWindow,
    required this.index5dPct,
    required this.index20dPct,
    required this.regimeNote,
    required this.recent,
  });

  final String date;
  final String note;
  final int limitUp;
  final int sealedUp;
  final int limitDown;
  final int sealedDown;
  final double brokenRate;
  final double? premiumPct;
  final double breadthPct;
  final int maxBoard;
  final Map<String, int> boardDist;
  final String regime;
  final int maWindow;
  final double index5dPct;
  final double index20dPct;
  final String regimeNote;
  final List<SentimentDay> recent;

  bool get regimeOn => regime == 'on';

  factory SentimentSnapshot.fromJson(Map<String, dynamic> json) {
    final dist = <String, int>{};
    final rawDist = json['board_dist'];
    if (rawDist is Map) {
      rawDist.forEach((k, v) => dist[k.toString()] = asInt(v));
    }
    return SentimentSnapshot(
      date: dateLabel(json['date']),
      note: json['note']?.toString() ?? '',
      limitUp: asInt(json['limit_up']),
      sealedUp: asInt(json['sealed_up']),
      limitDown: asInt(json['limit_down']),
      sealedDown: asInt(json['sealed_down']),
      brokenRate: asDouble(json['broken_rate']),
      premiumPct: json['premium_pct'] == null
          ? null
          : asDouble(json['premium_pct']),
      breadthPct: asDouble(json['breadth_pct']),
      maxBoard: asInt(json['max_board']),
      boardDist: dist,
      regime: json['regime']?.toString() ?? 'off',
      maWindow: asInt(json['ma_window']) == 0 ? 20 : asInt(json['ma_window']),
      index5dPct: asDouble(json['index_5d_pct']),
      index20dPct: asDouble(json['index_20d_pct']),
      regimeNote: json['regime_note']?.toString() ?? '',
      recent: ((json['recent'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => SentimentDay.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class LimitUpSnapshot {
  LimitUpSnapshot({
    required this.date,
    required this.count,
    required this.note,
    required this.items,
  });

  final String date;
  final int count;
  final String note;
  final List<LimitUpItem> items;

  factory LimitUpSnapshot.fromJson(Map<String, dynamic> json) => LimitUpSnapshot(
        date: json['date']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        note: json['note']?.toString() ?? '',
        items: (json['items'] as List? ?? [])
            .map((e) => LimitUpItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class LimitUpItem {
  LimitUpItem({
    required this.code,
    required this.name,
    required this.industry,
    required this.pctChg,
    required this.close,
    required this.amountWan,
    required this.boards,
    required this.firstLimitDay,
  });

  final String code;
  final String name;
  final String industry;
  final double pctChg;
  final double close;
  final double amountWan;
  final int boards;
  final String firstLimitDay;

  factory LimitUpItem.fromJson(Map<String, dynamic> json) => LimitUpItem(
        code: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        pctChg: (json['pct_chg'] as num?)?.toDouble() ?? 0,
        close: (json['close'] as num?)?.toDouble() ?? 0,
        amountWan: (json['amount'] as num?)?.toDouble() ?? 0,
        boards: (json['boards'] as num?)?.toInt() ?? 1,
        firstLimitDay: json['first_limit_day']?.toString() ?? '',
      );
}

/// 打板四池快照（涨停板 / 涨停炸板 / 跌停板 / 跌停炸板）。

/// 昨日涨停今日追踪：上一交易日涨停板在目标交易日的整体与个股表现。
class LimitUpTrackSnapshot {
  LimitUpTrackSnapshot({
    required this.available,
    required this.date,
    required this.prevDate,
    required this.source,
    required this.fromEastmoney,
    required this.note,
    required this.summary,
    required this.breakdown,
    required this.items,
    required this.history,
  });

  final bool available;
  final String date;
  final String prevDate;
  final String source;
  final bool fromEastmoney;
  final String note;
  final LimitUpTrackSummary summary;
  final LimitUpTrackBreakdown breakdown;
  final List<LimitUpTrackItem> items;
  final List<LimitUpTrackDay> history;

  factory LimitUpTrackSnapshot.fromJson(Map<String, dynamic> json) {
    final sum = json['summary'] is Map
        ? Map<String, dynamic>.from(json['summary'])
        : <String, dynamic>{};
    return LimitUpTrackSnapshot(
      available: json['available'] == true,
      date: dateLabel(json['date']),
      prevDate: dateLabel(json['prev_date']),
      source: json['source']?.toString() ?? 'local_daily',
      fromEastmoney: json['from_eastmoney'] == true,
      note: json['note']?.toString() ?? '',
      summary: LimitUpTrackSummary.fromJson(sum),
      breakdown: json['breakdown'] is Map
          ? LimitUpTrackBreakdown.fromJson(
              Map<String, dynamic>.from(json['breakdown'] as Map))
          : const LimitUpTrackBreakdown(),
      items: ((json['items'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => LimitUpTrackItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      history: ((json['history'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => LimitUpTrackDay.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

/// 昨日追踪按梯队/封板类型拆分的单组表现。
class LimitUpTrackBucket {
  LimitUpTrackBucket({
    required this.key,
    required this.label,
    required this.total,
    required this.traded,
    required this.promotedCount,
    required this.promotionRate,
    required this.brokenCount,
    required this.avgPct,
    required this.redRate,
    required this.avgOpenPct,
  });

  final String key;
  final String label;
  final int total;
  final int traded;
  final int promotedCount;
  final double promotionRate;
  final int brokenCount;
  final double? avgPct;
  final double redRate;
  final double? avgOpenPct;

  factory LimitUpTrackBucket.fromJson(Map<String, dynamic> json) =>
      LimitUpTrackBucket(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        total: asInt(json['total']),
        traded: asInt(json['traded']),
        promotedCount: asInt(json['promoted_count']),
        promotionRate: asDouble(json['promotion_rate']),
        brokenCount: asInt(json['broken_count']),
        avgPct: _nullableDouble(json['avg_pct']),
        redRate: asDouble(json['red_rate']),
        avgOpenPct: _nullableDouble(json['avg_open_pct']),
      );
}

/// 昨日梯队赚钱效应：boards=按昨日连板高度，types=按昨日封板类型。
class LimitUpTrackBreakdown {
  const LimitUpTrackBreakdown({
    this.boards = const [],
    this.types = const [],
  });

  final List<LimitUpTrackBucket> boards;
  final List<LimitUpTrackBucket> types;

  bool get isEmpty => boards.isEmpty && types.isEmpty;

  factory LimitUpTrackBreakdown.fromJson(Map<String, dynamic> json) {
    List<LimitUpTrackBucket> parse(String key) => ((json[key] as List?) ?? [])
        .whereType<Map>()
        .map((e) =>
            LimitUpTrackBucket.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return LimitUpTrackBreakdown(
      boards: parse('boards'),
      types: parse('types'),
    );
  }
}

class LimitUpTrackSummary {
  LimitUpTrackSummary({
    required this.total,
    required this.traded,
    required this.suspended,
    required this.avgPct,
    required this.medianPct,
    required this.maxPct,
    required this.minPct,
    required this.redCount,
    required this.redRate,
    required this.downCount,
    required this.flatCount,
    required this.avgOpenPct,
    required this.promotedCount,
    required this.promotionRate,
    required this.brokenCount,
    required this.brokenRate,
    required this.limitDownCount,
    required this.limitDownRate,
    required this.bigDropCount,
    required this.bigDropRate,
  });

  final int total;
  final int traded;
  final int suspended;
  final double? avgPct;
  final double? medianPct;
  final double? maxPct;
  final double? minPct;
  final int redCount;
  final double redRate;
  final int downCount;
  final int flatCount;
  final double? avgOpenPct;
  final int promotedCount;
  final double promotionRate;
  final int brokenCount;
  final double brokenRate;
  final int limitDownCount;
  final double limitDownRate;
  final int bigDropCount;
  final double bigDropRate;

  factory LimitUpTrackSummary.fromJson(Map<String, dynamic> json) =>
      LimitUpTrackSummary(
        total: asInt(json['total']),
        traded: asInt(json['traded']),
        suspended: asInt(json['suspended']),
        avgPct: _nullableDouble(json['avg_pct']),
        medianPct: _nullableDouble(json['median_pct']),
        maxPct: _nullableDouble(json['max_pct']),
        minPct: _nullableDouble(json['min_pct']),
        redCount: asInt(json['red_count']),
        redRate: asDouble(json['red_rate']),
        downCount: asInt(json['down_count']),
        flatCount: asInt(json['flat_count']),
        avgOpenPct: _nullableDouble(json['avg_open_pct']),
        promotedCount: asInt(json['promoted_count']),
        promotionRate: asDouble(json['promotion_rate']),
        brokenCount: asInt(json['broken_count']),
        brokenRate: asDouble(json['broken_rate']),
        limitDownCount: asInt(json['limit_down_count']),
        limitDownRate: asDouble(json['limit_down_rate']),
        bigDropCount: asInt(json['big_drop_count']),
        bigDropRate: asDouble(json['big_drop_rate']),
      );
}

class LimitUpTrackItem {
  LimitUpTrackItem({
    required this.code,
    required this.tsCode,
    required this.name,
    required this.industry,
    required this.yesterdayBoards,
    required this.yesterdayClose,
    required this.yesterdayType,
    required this.yesterdayStat,
    required this.todayClose,
    required this.todayPct,
    required this.openPct,
    required this.highPct,
    required this.lowPct,
    required this.todayAmountWan,
    required this.status,
    required this.statusLabel,
    required this.promoted,
    required this.broken,
    required this.limitDown,
    required this.nextBoards,
  });

  final String code;
  final String tsCode;
  final String name;
  final String industry;
  final int yesterdayBoards;
  final double? yesterdayClose;
  final String yesterdayType;
  final String yesterdayStat;
  final double? todayClose;
  final double? todayPct;
  final double? openPct;
  final double? highPct;
  final double? lowPct;
  final double? todayAmountWan;
  final String status;
  final String statusLabel;
  final bool promoted;
  final bool broken;
  final bool limitDown;
  final int? nextBoards;

  String get displayName => name.isNotEmpty ? name : code;

  factory LimitUpTrackItem.fromJson(Map<String, dynamic> json) => LimitUpTrackItem(
        code: json['code']?.toString() ?? '',
        tsCode: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        yesterdayBoards: asInt(json['yesterday_boards']),
        yesterdayClose: _nullableDouble(json['yesterday_close']),
        yesterdayType: json['yesterday_type']?.toString() ?? '',
        yesterdayStat: json['yesterday_stat']?.toString() ?? '',
        todayClose: _nullableDouble(json['today_close']),
        todayPct: _nullableDouble(json['today_pct']),
        openPct: _nullableDouble(json['open_pct']),
        highPct: _nullableDouble(json['high_pct']),
        lowPct: _nullableDouble(json['low_pct']),
        todayAmountWan: _nullableDouble(json['today_amount_wan']),
        status: json['status']?.toString() ?? '',
        statusLabel: json['status_label']?.toString() ?? '',
        promoted: json['promoted'] == true,
        broken: json['broken'] == true,
        limitDown: json['limit_down'] == true,
        nextBoards: json['next_boards'] == null ? null : asInt(json['next_boards']),
      );
}

class LimitUpTrackDay {
  LimitUpTrackDay({
    required this.day,
    required this.prevDay,
    required this.total,
    required this.avgPct,
    required this.medianPct,
    required this.redRate,
    required this.promotedCount,
    required this.promotionRate,
    required this.brokenCount,
    required this.limitDownCount,
    required this.bigDropCount,
  });

  final String day;
  final String prevDay;
  final int total;
  final double? avgPct;
  final double? medianPct;
  final double redRate;
  final int promotedCount;
  final double promotionRate;
  final int brokenCount;
  final int limitDownCount;
  final int bigDropCount;

  factory LimitUpTrackDay.fromJson(Map<String, dynamic> json) => LimitUpTrackDay(
        day: dateLabel(json['day']),
        prevDay: dateLabel(json['prev_day']),
        total: asInt(json['total']),
        avgPct: _nullableDouble(json['avg_pct']),
        medianPct: _nullableDouble(json['median_pct']),
        redRate: asDouble(json['red_rate']),
        promotedCount: asInt(json['promoted_count']),
        promotionRate: asDouble(json['promotion_rate']),
        brokenCount: asInt(json['broken_count']),
        limitDownCount: asInt(json['limit_down_count']),
        bigDropCount: asInt(json['big_drop_count']),
      );
}

class LimitPoolsSnapshot {
  LimitPoolsSnapshot({
    required this.date,
    required this.source,
    required this.fromEastmoney,
    required this.note,
    required this.summary,
    required this.limitUp,
    required this.brokenUp,
    required this.limitDown,
    required this.brokenDown,
  });

  final String date;
  final String source;
  final bool fromEastmoney; // true=东财榜单（含封单额/开板次数/封板时间）
  final String note;
  final LimitPoolSummary summary;
  final List<LimitPoolItem> limitUp;
  final List<LimitPoolItem> brokenUp;
  final List<LimitPoolItem> limitDown;
  final List<LimitPoolItem> brokenDown;

  factory LimitPoolsSnapshot.fromJson(Map<String, dynamic> json) {
    List<LimitPoolItem> parse(String key) => ((json[key] as List?) ?? [])
        .whereType<Map>()
        .map((e) => LimitPoolItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return LimitPoolsSnapshot(
      date: dateLabel(json['date']),
      source: json['source']?.toString() ?? 'local_daily',
      fromEastmoney: json['from_eastmoney'] == true,
      note: json['note']?.toString() ?? '',
      summary: LimitPoolSummary.fromJson(
          Map<String, dynamic>.from(json['summary'] as Map? ?? {})),
      limitUp: parse('limit_up'),
      brokenUp: parse('broken_up'),
      limitDown: parse('limit_down'),
      brokenDown: parse('broken_down'),
    );
  }
}

class LimitPoolSummary {
  LimitPoolSummary({
    required this.limitUp,
    required this.brokenUp,
    required this.limitDown,
    required this.brokenDown,
    required this.upSealedRate,
    required this.downSealedRate,
    required this.oneWord,
    required this.oneWordRate,
    required this.resume,
    required this.resumeRate,
    required this.multiBoard,
    required this.multiBoardRate,
    required this.maxBoard,
    required this.boardDist,
  });

  final int limitUp;
  final int brokenUp;
  final int limitDown;
  final int brokenDown;
  final double upSealedRate; // 涨停封板率 = 涨停板/(涨停板+涨停炸板)
  final double downSealedRate; // 跌停封死率
  final int oneWord;
  final double oneWordRate;
  final int resume;
  final double resumeRate;
  final int multiBoard;
  final double multiBoardRate;
  final int maxBoard;
  final Map<String, int> boardDist;

  factory LimitPoolSummary.fromJson(Map<String, dynamic> json) {
    final dist = <String, int>{};
    final rawDist = json['board_dist'];
    if (rawDist is Map) {
      rawDist.forEach((k, v) => dist[k.toString()] = asInt(v));
    }
    return LimitPoolSummary(
      limitUp: asInt(json['limit_up']),
      brokenUp: asInt(json['broken_up']),
      limitDown: asInt(json['limit_down']),
      brokenDown: asInt(json['broken_down']),
      upSealedRate: asDouble(json['up_sealed_rate']),
      downSealedRate: asDouble(json['down_sealed_rate']),
      oneWord: asInt(json['one_word']),
      oneWordRate: asDouble(json['one_word_rate']),
      resume: asInt(json['resume']),
      resumeRate: asDouble(json['resume_rate']),
      multiBoard: asInt(json['multi_board']),
      multiBoardRate: asDouble(json['multi_board_rate']),
      maxBoard: asInt(json['max_board']),
      boardDist: dist,
    );
  }
}

class LimitPoolItem {
  LimitPoolItem({
    required this.code,
    required this.tsCode,
    required this.name,
    required this.industry,
    this.close,
    this.pctChg,
    this.amountWan,
    this.turnoverRate,
    this.floatMvYi,
    this.limitPrice,
    this.fundWan,
    this.firstTime = '',
    this.lastTime = '',
    this.openTimes,
    this.boards,
    this.days,
    this.stat = '',
    this.oneWord = false,
    this.tWord = false,
    this.prevBoards,
    this.prevDownStreak,
    this.lowPct,
  });

  final String code;
  final String tsCode;
  final String name;
  final String industry;
  final double? close;
  final double? pctChg;
  final double? amountWan;
  final double? turnoverRate;
  final double? floatMvYi;
  final double? limitPrice;
  final double? fundWan;
  final String firstTime;
  final String lastTime;
  final int? openTimes;
  final int? boards;
  final int? days;
  final String stat;
  final bool oneWord;
  final bool tWord;
  final int? prevBoards;
  final int? prevDownStreak;
  final double? lowPct;

  String get displayName => name.isNotEmpty ? name : code;

  static double? _d(dynamic v) => v == null ? null : asDouble(v);
  static int? _i(dynamic v) => v == null ? null : asInt(v);

  factory LimitPoolItem.fromJson(Map<String, dynamic> json) => LimitPoolItem(
        code: json['code']?.toString() ?? '',
        tsCode: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        close: _d(json['close']),
        pctChg: _d(json['pct_chg']),
        amountWan: _d(json['amount_wan']),
        turnoverRate: _d(json['turnover_rate']),
        floatMvYi: _d(json['float_mv_yi']),
        limitPrice: _d(json['limit_price']),
        fundWan: _d(json['fund_wan']),
        firstTime: json['first_time']?.toString() ?? '',
        lastTime: json['last_time']?.toString() ?? '',
        openTimes: _i(json['open_times']),
        boards: _i(json['boards']),
        days: _i(json['days']),
        stat: json['stat']?.toString() ?? '',
        oneWord: json['one_word'] == true,
        tWord: json['t_word'] == true,
        prevBoards: _i(json['prev_boards']),
        prevDownStreak: _i(json['prev_down_streak']),
        lowPct: _d(json['low_pct']),
      );
}

class LeadersSnapshot {
  LeadersSnapshot({
    required this.date,
    required this.count,
    required this.note,
    required this.sectors,
  });

  final String date;
  final int count;
  final String note;
  final List<SectorLeader> sectors;

  factory LeadersSnapshot.fromJson(Map<String, dynamic> json) => LeadersSnapshot(
        date: json['date']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        note: json['note']?.toString() ?? '',
        sectors: (json['sectors'] as List? ?? [])
            .map((e) => SectorLeader.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SectorLeader {
  SectorLeader({
    required this.industry,
    required this.avgPctChg,
    required this.count,
    required this.leaderCode,
    required this.leaderName,
    required this.leaderPctChg,
    required this.leaderClose,
    this.limitUpCount = 0,
    this.sealedCount = 0,
    this.boardsMax = 0,
    this.pct5d,
    this.hotDays5d = 0,
    this.leaderBoards = 0,
    this.up = 0,
  });

  final String industry;
  final double avgPctChg;
  final int count;
  final String leaderCode;
  final String leaderName;
  final double leaderPctChg;
  final double leaderClose;
  final int limitUpCount;
  final int sealedCount;
  final int boardsMax;
  final double? pct5d;
  final int hotDays5d;
  final int leaderBoards;
  final int up;

  factory SectorLeader.fromJson(Map<String, dynamic> json) {
    final leader = Map<String, dynamic>.from(json['leader'] as Map? ?? {});
    return SectorLeader(
      industry: json['industry']?.toString() ?? '',
      avgPctChg: (json['avg_pct_chg'] as num?)?.toDouble() ?? 0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      leaderCode: leader['ts_code']?.toString() ?? '',
      leaderName: leader['name']?.toString() ?? '',
      leaderPctChg: (leader['pct_chg'] as num?)?.toDouble() ?? 0,
      leaderClose: (leader['close'] as num?)?.toDouble() ?? 0,
      limitUpCount: asInt(json['limit_up_count']),
      sealedCount: asInt(json['sealed_count']),
      boardsMax: asInt(json['boards_max']),
      pct5d: json['pct_5d'] == null ? null : asDouble(json['pct_5d']),
      hotDays5d: asInt(json['hot_days_5d']),
      leaderBoards: asInt(leader['boards']),
      up: asInt(json['up']),
    );
  }
}

// ---------------- 明日打板预演计划 ----------------

Map<String, dynamic> _playbookMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<Map<String, dynamic>> _playbookMaps(dynamic v) => ((v as List?) ?? [])
    .whereType<Map>()
    .map((e) => Map<String, dynamic>.from(e))
    .toList();

/// 竞价观察点：观察什么 + 具体阈值/说明。
class PlaybookWatch {
  const PlaybookWatch({required this.label, required this.detail});

  final String label;
  final String detail;

  factory PlaybookWatch.fromJson(Map<String, dynamic> json) => PlaybookWatch(
        label: json['label']?.toString() ?? '',
        detail: json['detail']?.toString() ?? '',
      );
}

/// 情景分支：什么条件 → 持仓怎么做 / 空仓怎么做 / 仓位上限。
class PlaybookScenario {
  const PlaybookScenario({
    required this.key,
    required this.label,
    required this.condition,
    required this.hold,
    required this.entry,
    required this.position,
  });

  final String key;
  final String label;
  final String condition;
  final String hold;
  final String entry;
  final String position;

  factory PlaybookScenario.fromJson(Map<String, dynamic> json) =>
      PlaybookScenario(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        condition: json['condition']?.toString() ?? '',
        hold: json['hold']?.toString() ?? '',
        entry: json['entry']?.toString() ?? '',
        position: json['position']?.toString() ?? '',
      );
}

/// 竞价观察：强/平阈值、竞价金额参考线与观察清单。
class PlaybookAuction {
  PlaybookAuction({
    required this.strongOpenPct,
    required this.neutralOpenPct,
    required this.refAmountWan,
    required this.watch,
  });

  final double strongOpenPct;
  final double neutralOpenPct;
  final double? refAmountWan;
  final List<PlaybookWatch> watch;

  factory PlaybookAuction.fromJson(Map<String, dynamic> json) =>
      PlaybookAuction(
        strongOpenPct: asDouble(json['strong_open_pct']),
        neutralOpenPct: asDouble(json['neutral_open_pct']),
        refAmountWan: _nullableDouble(json['ref_amount_wan']),
        watch: _playbookMaps(json['watch']).map(PlaybookWatch.fromJson).toList(),
      );
}

/// 关键价位：明日涨停/跌停价、昨收防守位、止损参考。
class PlaybookLevels {
  PlaybookLevels({
    required this.prevClose,
    required this.limitUp,
    required this.limitDown,
    required this.defense,
    required this.stopLoss,
    required this.stopPct,
    required this.limitRatioPct,
  });

  final double? prevClose;
  final double? limitUp;
  final double? limitDown;
  final double? defense;
  final double? stopLoss;
  final double? stopPct;
  final double limitRatioPct;

  factory PlaybookLevels.fromJson(Map<String, dynamic> json) => PlaybookLevels(
        prevClose: _nullableDouble(json['prev_close']),
        limitUp: _nullableDouble(json['limit_up']),
        limitDown: _nullableDouble(json['limit_down']),
        defense: _nullableDouble(json['defense']),
        stopLoss: _nullableDouble(json['stop_loss']),
        stopPct: _nullableDouble(json['stop_pct']),
        limitRatioPct: asDouble(json['limit_ratio_pct']),
      );
}

/// 次日再封板经验概率（与个股详情同一口径的历史统计）。
class PlaybookOdds {
  PlaybookOdds({
    required this.available,
    required this.probPct,
    required this.rawRatePct,
    required this.baseRatePct,
    required this.sampleCount,
    required this.level,
    required this.ciLowPct,
    required this.ciHighPct,
    required this.sampleWarning,
    required this.note,
  });

  final bool available;
  final double? probPct;
  final double? rawRatePct;
  final double? baseRatePct;
  final int sampleCount;
  final String level;
  final double? ciLowPct;
  final double? ciHighPct;
  final bool sampleWarning;
  final String note;

  factory PlaybookOdds.fromJson(Map<String, dynamic> json) => PlaybookOdds(
        available: json['available'] == true,
        probPct: _nullableDouble(json['prob_pct']),
        rawRatePct: _nullableDouble(json['raw_rate_pct']),
        baseRatePct: _nullableDouble(json['base_rate_pct']),
        sampleCount: asInt(json['sample_count']),
        level: json['level']?.toString() ?? '',
        ciLowPct: _nullableDouble(json['ci_low_pct']),
        ciHighPct: _nullableDouble(json['ci_high_pct']),
        sampleWarning: json['sample_warning'] == true,
        note: json['note']?.toString() ?? '',
      );
}

/// 昨日梯队（首板/2板/3板+）今日已实现的赚钱效应。
class PlaybookLadder {
  PlaybookLadder({
    required this.key,
    required this.label,
    required this.total,
    required this.promotionRate,
    required this.avgPct,
    required this.avgOpenPct,
    required this.redRate,
  });

  final String key;
  final String label;
  final int total;
  final double promotionRate;
  final double? avgPct;
  final double? avgOpenPct;
  final double? redRate;

  factory PlaybookLadder.fromJson(Map<String, dynamic> json) => PlaybookLadder(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        total: asInt(json['total']),
        promotionRate: asDouble(json['promotion_rate']),
        avgPct: _nullableDouble(json['avg_pct']),
        avgOpenPct: _nullableDouble(json['avg_open_pct']),
        redRate: _nullableDouble(json['red_rate']),
      );
}

/// 昨日涨停今日已实现的整体溢价/晋级情况。
class PlaybookPrevPremium {
  PlaybookPrevPremium({
    required this.available,
    required this.date,
    required this.prevDate,
    required this.avgPct,
    required this.avgOpenPct,
    required this.redRate,
    required this.promotionRate,
    required this.brokenRate,
    required this.limitDownRate,
    required this.bigDropRate,
  });

  final bool available;
  final String date;
  final String prevDate;
  final double? avgPct;
  final double? avgOpenPct;
  final double? redRate;
  final double? promotionRate;
  final double? brokenRate;
  final double? limitDownRate;
  final double? bigDropRate;

  factory PlaybookPrevPremium.fromJson(Map<String, dynamic> json) =>
      PlaybookPrevPremium(
        available: json['available'] == true,
        date: dateLabel(json['date']),
        prevDate: dateLabel(json['prev_date']),
        avgPct: _nullableDouble(json['avg_pct']),
        avgOpenPct: _nullableDouble(json['avg_open_pct']),
        redRate: _nullableDouble(json['red_rate']),
        promotionRate: _nullableDouble(json['promotion_rate']),
        brokenRate: _nullableDouble(json['broken_rate']),
        limitDownRate: _nullableDouble(json['limit_down_rate']),
        bigDropRate: _nullableDouble(json['big_drop_rate']),
      );
}

/// 预演计划的市场环境：温度、封板率、昨日涨停溢价、梯队与仓位建议。
class PlaybookMarket {
  PlaybookMarket({
    required this.tempAvailable,
    required this.tempScore,
    required this.tempGrade,
    required this.tempGradeKey,
    required this.tempChange,
    required this.limitUp,
    required this.brokenUp,
    required this.sealRate,
    required this.maxBoard,
    required this.boardDist,
    required this.prevPremium,
    required this.ladder,
    required this.positionCap,
    required this.positionAdvice,
    required this.summary,
  });

  final bool tempAvailable;
  final double? tempScore;
  final String tempGrade;
  final String tempGradeKey;
  final double? tempChange;
  final int limitUp;
  final int brokenUp;
  final double? sealRate;
  final int maxBoard;
  final Map<String, int> boardDist;
  final PlaybookPrevPremium prevPremium;
  final List<PlaybookLadder> ladder;
  final String positionCap;
  final String positionAdvice;
  final String summary;

  factory PlaybookMarket.fromJson(Map<String, dynamic> json) {
    final temp = _playbookMap(json['temperature']);
    final prev = _playbookMap(json['prev_premium']);
    final pos = _playbookMap(json['position']);
    final dist = <String, int>{};
    _playbookMap(json['board_dist']).forEach((k, v) => dist[k] = asInt(v));
    return PlaybookMarket(
      tempAvailable: temp['available'] == true,
      tempScore: _nullableDouble(temp['score']),
      tempGrade: temp['grade']?.toString() ?? '—',
      tempGradeKey: temp['grade_key']?.toString() ?? '',
      tempChange: _nullableDouble(temp['change']),
      limitUp: asInt(json['limit_up']),
      brokenUp: asInt(json['broken_up']),
      sealRate: _nullableDouble(json['seal_rate']),
      maxBoard: asInt(json['max_board']),
      boardDist: dist,
      prevPremium: PlaybookPrevPremium.fromJson(prev),
      ladder: _playbookMaps(json['ladder']).map(PlaybookLadder.fromJson).toList(),
      positionCap: pos['cap']?.toString() ?? '',
      positionAdvice: pos['advice']?.toString() ?? '',
      summary: json['summary']?.toString() ?? '',
    );
  }
}

/// 单只涨停股的明日预演计划。
class PlaybookPlan {
  PlaybookPlan({
    required this.code,
    required this.tsCode,
    required this.name,
    required this.industry,
    required this.close,
    required this.boards,
    required this.stat,
    required this.oneWord,
    required this.tWord,
    required this.resume,
    required this.openTimes,
    required this.firstTime,
    required this.lastTime,
    required this.fundWan,
    required this.sealRatioPct,
    required this.floatMvYi,
    required this.turnoverRate,
    required this.amountWan,
    required this.sealGrade,
    required this.sealGradeLabel,
    required this.setup,
    required this.setupLabel,
    required this.bias,
    required this.biasLabel,
    this.maxPositionPct = 0,
    this.maxPositionText = '',
    required this.score,
    required this.summary,
    required this.auction,
    required this.scenarios,
    required this.levels,
    required this.odds,
    required this.risks,
  });

  final String code;
  final String tsCode;
  final String name;
  final String industry;
  final double? close;
  final int boards;
  final String stat;
  final bool oneWord;
  final bool tWord;
  final bool resume;
  final int? openTimes;
  final String firstTime;
  final String lastTime;
  final double? fundWan;
  final double? sealRatioPct;
  final double? floatMvYi;
  final double? turnoverRate;
  final double? amountWan;
  final String sealGrade;
  final String sealGradeLabel;
  final String setup;
  final String setupLabel;

  /// focus 重点 / watch 观察 / avoid 回避
  final String bias;
  final String biasLabel;

  /// 该股建议仓位上限（占总资产百分比，如 20 表示 2 成）；0 表示回避不建仓。
  final double maxPositionPct;

  /// 仓位上限文案（如「≤2成」），与 maxPositionPct 同源。
  final String maxPositionText;
  final int score;
  final String summary;
  final PlaybookAuction auction;
  final List<PlaybookScenario> scenarios;
  final PlaybookLevels levels;
  final PlaybookOdds odds;
  final List<String> risks;

  String get displayName => name.isNotEmpty ? name : code;

  factory PlaybookPlan.fromJson(Map<String, dynamic> json) => PlaybookPlan(
        code: json['code']?.toString() ?? '',
        tsCode: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        close: _nullableDouble(json['close']),
        boards: asInt(json['boards'], 1),
        stat: json['stat']?.toString() ?? '',
        oneWord: json['one_word'] == true,
        tWord: json['t_word'] == true,
        resume: json['resume'] == true,
        openTimes:
            json['open_times'] == null ? null : asInt(json['open_times']),
        firstTime: json['first_time']?.toString() ?? '',
        lastTime: json['last_time']?.toString() ?? '',
        fundWan: _nullableDouble(json['fund_wan']),
        sealRatioPct: _nullableDouble(json['seal_ratio_pct']),
        floatMvYi: _nullableDouble(json['float_mv_yi']),
        turnoverRate: _nullableDouble(json['turnover_rate']),
        amountWan: _nullableDouble(json['amount_wan']),
        sealGrade: json['seal_grade']?.toString() ?? '',
        sealGradeLabel: json['seal_grade_label']?.toString() ?? '',
        setup: json['setup']?.toString() ?? '',
        setupLabel: json['setup_label']?.toString() ?? '',
        bias: json['bias']?.toString() ?? 'watch',
        biasLabel: json['bias_label']?.toString() ?? '',
        maxPositionPct: json['max_position_pct'] != null
            ? asDouble(json['max_position_pct'])
            : (json['bias'] == 'avoid'
                ? 0.0
                : (json['bias'] == 'focus' ? 20.0 : 10.0)),
        maxPositionText: json['max_position_text']?.toString() ?? '',
        score: asInt(json['score']),
        summary: json['summary']?.toString() ?? '',
        auction: PlaybookAuction.fromJson(_playbookMap(json['auction'])),
        scenarios: _playbookMaps(json['scenarios'])
            .map(PlaybookScenario.fromJson)
            .toList(),
        levels: PlaybookLevels.fromJson(_playbookMap(json['levels'])),
        odds: PlaybookOdds.fromJson(_playbookMap(json['odds'])),
        risks: ((json['risks'] as List?) ?? [])
            .map((e) => e.toString())
            .toList(),
      );
}

/// 明日打板预演计划快照：市场环境 + 全涨停池预案。
class LimitUpPlaybookSnapshot {
  LimitUpPlaybookSnapshot({
    required this.available,
    required this.date,
    required this.nextLabel,
    required this.source,
    required this.fromEastmoney,
    required this.note,
    required this.market,
    required this.plans,
    required this.counts,
  });

  final bool available;
  final String date;
  final String nextLabel;
  final String source;
  final bool fromEastmoney;
  final String note;
  final PlaybookMarket market;
  final List<PlaybookPlan> plans;
  final Map<String, int> counts;

  factory LimitUpPlaybookSnapshot.fromJson(Map<String, dynamic> json) {
    final counts = <String, int>{};
    _playbookMap(json['counts']).forEach((k, v) => counts[k] = asInt(v));
    return LimitUpPlaybookSnapshot(
      available: json['available'] == true,
      date: dateLabel(json['date']),
      nextLabel: json['next_label']?.toString() ?? '下一交易日',
      source: json['source']?.toString() ?? 'local_daily',
      fromEastmoney: json['from_eastmoney'] == true,
      note: json['note']?.toString() ?? '',
      market: PlaybookMarket.fromJson(_playbookMap(json['market'])),
      plans: _playbookMaps(json['plans'])
          .map(PlaybookPlan.fromJson)
          .toList(),
      counts: counts,
    );
  }

  PlaybookPlan? planFor(String code) {
    final c = code.split('.').first;
    for (final p in plans) {
      if (p.code == c) return p;
    }
    return null;
  }
}

// ---------------- 预演规则验证 ----------------

/// 一组样本的次日表现统计：均价/中位数、开盘、收红率、晋级率、炸板率、跌停/大跌率。
class ReviewStats {
  ReviewStats({
    required this.total,
    required this.quoted,
    required this.avgPct,
    required this.medianPct,
    required this.avgOpenPct,
    required this.redRate,
    required this.promotionRate,
    required this.brokenRate,
    required this.limitDownRate,
    required this.bigDropRate,
  });

  final int total;
  final int quoted;
  final double? avgPct;
  final double? medianPct;
  final double? avgOpenPct;
  final double redRate;
  final double promotionRate;
  final double brokenRate;
  final double limitDownRate;
  final double bigDropRate;

  factory ReviewStats.fromJson(Map<String, dynamic> json) => ReviewStats(
        total: asInt(json['total']),
        quoted: asInt(json['quoted']),
        avgPct: _nullableDouble(json['avg_pct']),
        medianPct: _nullableDouble(json['median_pct']),
        avgOpenPct: _nullableDouble(json['avg_open_pct']),
        redRate: asDouble(json['red_rate']),
        promotionRate: asDouble(json['promotion_rate']),
        brokenRate: asDouble(json['broken_rate']),
        limitDownRate: asDouble(json['limit_down_rate']),
        bigDropRate: asDouble(json['big_drop_rate']),
      );
}

/// 某个标签分组的胜率统计。
class ReviewGroup {
  ReviewGroup({required this.key, required this.label, required this.stats});

  final String key;
  final String label;
  final ReviewStats stats;

  factory ReviewGroup.fromJson(Map<String, dynamic> json) => ReviewGroup(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        stats: ReviewStats.fromJson(_playbookMap(json)),
      );
}

/// 一个验证维度（优先级 / 定位标签 / 封板强度 / 连板梯队 / 市场温度）及其分组。
class ReviewDimension {
  ReviewDimension({
    required this.key,
    required this.label,
    required this.desc,
    required this.groups,
  });

  final String key;
  final String label;
  final String desc;
  final List<ReviewGroup> groups;

  factory ReviewDimension.fromJson(Map<String, dynamic> json) => ReviewDimension(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        desc: json['desc']?.toString() ?? '',
        groups: _playbookMaps(json['groups']).map(ReviewGroup.fromJson).toList(),
      );
}

/// 验证区间内某一交易日的整体与分优先级表现。
class ReviewDaily {
  ReviewDaily({
    required this.date,
    required this.nextDate,
    required this.total,
    required this.focusCount,
    required this.watchCount,
    required this.avoidCount,
    required this.focusAvgPct,
    required this.watchAvgPct,
    required this.avoidAvgPct,
    required this.avgPct,
    required this.promotionRate,
  });

  final String date;
  final String nextDate;
  final int total;
  final int focusCount;
  final int watchCount;
  final int avoidCount;
  final double? focusAvgPct;
  final double? watchAvgPct;
  final double? avoidAvgPct;
  final double? avgPct;
  final double promotionRate;

  factory ReviewDaily.fromJson(Map<String, dynamic> json) => ReviewDaily(
        date: dateLabel(json['date']),
        nextDate: dateLabel(json['next_date']),
        total: asInt(json['total']),
        focusCount: asInt(json['focus_count']),
        watchCount: asInt(json['watch_count']),
        avoidCount: asInt(json['avoid_count']),
        focusAvgPct: _nullableDouble(json['focus_avg_pct']),
        watchAvgPct: _nullableDouble(json['watch_avg_pct']),
        avoidAvgPct: _nullableDouble(json['avoid_avg_pct']),
        avgPct: _nullableDouble(json['avg_pct']),
        promotionRate: asDouble(json['promotion_rate']),
      );
}

/// 重点/回避区分度结论。
class ReviewSummary {
  ReviewSummary({
    required this.verdictKey,
    required this.verdict,
    required this.spreadPct,
    required this.focusAvgPct,
    required this.avoidAvgPct,
    required this.focusPromotionRate,
    required this.avoidPromotionRate,
    required this.focusTotal,
    required this.avoidTotal,
  });

  /// good / mild / flat / inverted / insufficient
  final String verdictKey;
  final String verdict;
  final double? spreadPct;
  final double? focusAvgPct;
  final double? avoidAvgPct;
  final double? focusPromotionRate;
  final double? avoidPromotionRate;
  final int focusTotal;
  final int avoidTotal;

  factory ReviewSummary.fromJson(Map<String, dynamic> json) => ReviewSummary(
        verdictKey: json['verdict_key']?.toString() ?? 'insufficient',
        verdict: json['verdict']?.toString() ?? '',
        spreadPct: _nullableDouble(json['spread_pct']),
        focusAvgPct: _nullableDouble(json['focus_avg_pct']),
        avoidAvgPct: _nullableDouble(json['avoid_avg_pct']),
        focusPromotionRate: _nullableDouble(json['focus_promotion_rate']),
        avoidPromotionRate: _nullableDouble(json['avoid_promotion_rate']),
        focusTotal: asInt(json['focus_total']),
        avoidTotal: asInt(json['avoid_total']),
      );
}

/// 预演规则验证快照：总体 + 分维度分组 + 逐日序列 + 结论。
class LimitUpReviewSnapshot {
  LimitUpReviewSnapshot({
    required this.available,
    required this.date,
    required this.window,
    required this.start,
    required this.end,
    required this.days,
    required this.stockDays,
    required this.overall,
    required this.dimensions,
    required this.summary,
    required this.daily,
    required this.note,
  });

  final bool available;
  final String date;
  final int window;
  final String start;
  final String end;
  final int days;
  final int stockDays;
  final ReviewStats? overall;
  final List<ReviewDimension> dimensions;
  final ReviewSummary? summary;
  final List<ReviewDaily> daily;
  final String note;

  factory LimitUpReviewSnapshot.fromJson(Map<String, dynamic> json) {
    final overallJson = _playbookMap(json['overall']);
    final summaryJson = _playbookMap(json['summary']);
    return LimitUpReviewSnapshot(
      available: json['available'] == true,
      date: dateLabel(json['date']),
      window: asInt(json['window'], 20),
      start: dateLabel(json['start']),
      end: dateLabel(json['end']),
      days: asInt(json['days']),
      stockDays: asInt(json['stock_days']),
      overall: overallJson.isEmpty ? null : ReviewStats.fromJson(overallJson),
      dimensions: _playbookMaps(json['dimensions'])
          .map(ReviewDimension.fromJson)
          .toList(),
      summary: summaryJson.isEmpty ? null : ReviewSummary.fromJson(summaryJson),
      daily: _playbookMaps(json['daily']).map(ReviewDaily.fromJson).toList(),
      note: json['note']?.toString() ?? '',
    );
  }
}
