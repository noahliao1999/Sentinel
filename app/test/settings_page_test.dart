import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/quant/quant_models.dart';
import 'package:app/features/settings/settings_page.dart';
import 'package:app/features/settings/settings_repository.dart';

SettingsOverview _overview({
  String baseUrl = '',
  String model = '',
  bool apiKeySet = false,
  bool hasData = true,
  String tokenPreview = '',
}) {
  return SettingsOverview(
    service: ServiceInfo(
      name: '哨兵 Sentinel',
      version: '1.0.0',
      serverUrl: 'http://127.0.0.1:8002',
      python: '3.13.12',
      platform: 'macOS',
      dataDir: '/tmp/vigil-data',
      startedAt: '2026-12-20T15:00:00+08:00',
      uptimeSec: 3725,
    ),
    tushare: TushareInfo(
      configured: tokenPreview.isNotEmpty,
      preview: tokenPreview,
      tokenFile: '/tmp/vigil-data/token.txt',
      industry: IndustryInfo(
        ready: true,
        file: '/tmp/vigil-data/industry.csv',
        updatedAt: '2026-12-19T16:42:59+08:00',
        sizeBytes: 189991,
      ),
    ),
    llm: LlmConfig(
      baseUrl: baseUrl,
      model: model,
      apiKeySet: apiKeySet,
      configured: baseUrl.isNotEmpty && model.isNotEmpty,
    ),
    llmFile: '/tmp/vigil-data/llm_config.json',
    data: DataSummary.fromJson({
      'has_data': hasData,
      'years': hasData ? [2025, 2026] : [],
      'start': hasData ? '2025-01-02' : null,
      'end': hasData ? '2026-12-18' : null,
      'trading_days': hasData ? 366 : 0,
      'rows': hasData ? 1250000 : 0,
      'stocks': hasData ? 5611 : 0,
      'size_bytes': hasData ? 78000000 : 0,
      'files': hasData
          ? [
              {
                'year': 2025,
                'rows': 600000,
                'stocks': 5500,
                'trading_days': 242,
                'start': '2025-01-02',
                'end': '2025-12-31',
                'size_bytes': 38000000,
              },
              {
                'year': 2026,
                'rows': 650000,
                'stocks': 5611,
                'trading_days': 124,
                'start': '2026-01-05',
                'end': '2026-12-18',
                'size_bytes': 40000000,
              },
            ]
          : [],
    }),
    cache: CacheInfo(
      dir: '/tmp/vigil-data/limit_pools',
      files: 1,
      latest: '2026-12-18',
      sizeBytes: 39807,
    ),
    note: '所有配置只保存在本机数据目录',
  );
}

class _FakeSettingsRepo extends SettingsRepository {
  _FakeSettingsRepo() : super(ApiClient(baseUrl: 'http://127.0.0.1:1'));

  String savedBase = '';
  String savedModel = '';
  String savedKey = '';
  String savedToken = '';
  bool llmCleared = false;
  bool tokenCleared = false;
  bool cacheCleared = false;
  bool industryRefreshed = false;
  int? pulledYears;
  String? pulledStart;
  String? pulledEnd;
  int overviewCalls = 0;
  int permissionCalls = 0;
  bool permissionRefresh = false;

  @override
  Future<TusharePermission> tusharePermission({bool refresh = false}) async {
    permissionCalls++;
    permissionRefresh = refresh;
    return TusharePermission(
      ok: true,
      tier: 'unverifiable',
      tierLabel: '无法由接口推断，请到官网权限中心查看',
      message: '实测 14 个接口；接口能否调通不能反推积分数。',
      note: 'Tushare 没有查询积分的 API；接口能否调通不能反推积分。',
      checkedAt: '2026-12-21T18:56:35+08:00',
      checks: [
        PermissionCheck(api: 'daily', name: '日线行情', minPoints: '120 起',
            allowed: true, rows: 5575, reason: '', category: 'points'),
        PermissionCheck(api: 'daily_basic', name: '每日指标（量比 / 换手）',
            minPoints: '2000 起', allowed: true, rows: 5575, reason: '', category: 'points'),
        PermissionCheck(api: 'news', name: '新闻资讯', minPoints: '单独开通',
            allowed: false, status: 'denied', reason: '没有接口访问权限', category: 'standalone'),
        PermissionCheck(api: 'stk_mins', name: '历史分时（stk_mins）',
            minPoints: '单独开通', allowed: false, status: 'limited', rows: 0,
            reason: '被限频，本次一行数据都没拉到，不算可用', category: 'standalone'),
        PermissionCheck(api: 'rt_min', name: '实时分时（rt_min）',
            minPoints: '单独开通', allowed: false, status: 'limited', rows: 0,
            reason: '被限频，本次一行数据都没拉到，不算可用', category: 'standalone'),
        PermissionCheck(api: 'rt_k', name: '实时分钟（rt_k）',
            minPoints: '单独开通', allowed: false, status: 'denied',
            reason: '没有接口访问权限', category: 'standalone'),
      ],
      points: [
        PermissionCheck(api: 'daily', name: '日线行情', minPoints: '120 起',
            allowed: true, rows: 5575, reason: '', category: 'points'),
        PermissionCheck(api: 'daily_basic', name: '每日指标（量比 / 换手）',
            minPoints: '2000 起', allowed: true, rows: 5575, reason: '', category: 'points'),
      ],
      standalone: [
        PermissionCheck(api: 'news', name: '新闻资讯', minPoints: '单独开通',
            allowed: false, status: 'denied', reason: '没有接口访问权限', category: 'standalone'),
        PermissionCheck(api: 'stk_mins', name: '历史分时（stk_mins）',
            minPoints: '单独开通', allowed: false, status: 'limited', rows: 0,
            reason: '被限频，本次一行数据都没拉到，不算可用', category: 'standalone'),
        PermissionCheck(api: 'rt_min', name: '实时分时（rt_min）',
            minPoints: '单独开通', allowed: false, status: 'limited', rows: 0,
            reason: '被限频，本次一行数据都没拉到，不算可用', category: 'standalone'),
        PermissionCheck(api: 'rt_k', name: '实时分钟（rt_k）',
            minPoints: '单独开通', allowed: false, status: 'denied',
            reason: '没有接口访问权限', category: 'standalone'),
      ],
    );
  }

  @override
  Future<SettingsOverview> overview() async {
    overviewCalls++;
    return _overview(
      baseUrl: savedBase,
      model: savedModel,
      apiKeySet: savedKey.isNotEmpty,
      tokenPreview: savedToken.isEmpty
          ? ''
          : '••••${savedToken.substring(savedToken.length - 4)}',
    );
  }

  @override
  Future<int> ping() async => 12;

  @override
  Future<void> saveToken(String token) async {
    savedToken = token;
  }

  @override
  Future<void> clearToken() async {
    tokenCleared = true;
    savedToken = '';
  }

  @override
  Future<CheckResult> checkTushare({String token = ''}) async {
    return CheckResult(
        ok: true, message: 'Token 可用：近 14 天返回 10 个交易日（最近 2026-12-18）');
  }

  @override
  Future<int> refreshIndustry() async {
    industryRefreshed = true;
    return 5781;
  }

  @override
  Future<LlmConfig> saveLlmConfig({
    required String baseUrl,
    required String model,
    String apiKey = '',
  }) async {
    savedBase = baseUrl;
    savedModel = model;
    savedKey = apiKey;
    return LlmConfig(
        baseUrl: baseUrl,
        model: model,
        apiKeySet: apiKey.isNotEmpty,
        configured: true);
  }

  @override
  Future<void> clearLlmConfig() async {
    llmCleared = true;
    savedBase = '';
    savedModel = '';
    savedKey = '';
  }

  @override
  Future<CheckResult> testLlm() async => CheckResult(
      ok: true, message: '连接成功，模型回复：ok', latencyMs: 320, model: savedModel);

  @override
  Future<String> startPull({int? years, String? start, String? end}) async {
    pulledYears = years;
    pulledStart = start;
    pulledEnd = end;
    return 'task-1';
  }

  @override
  Future<Map<String, dynamic>> pullStatus(String taskId) async => {
        'task_id': taskId,
        'status': 'done',
        'done': 3,
        'total': 3,
        'message': '完成，新增 3 个交易日、9000 条记录',
      };

  @override
  Future<CacheClearResult> clearCache() async {
    cacheCleared = true;
    return CacheClearResult(
        ok: true, removedFiles: 1, freedBytes: 39807, message: '已清理 1 个缓存文件并重置内存缓存');
  }
}

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(InkWell, label).first);
  await tester.pumpAndSettle();
}

Widget _host(_FakeSettingsRepo repo,
        {LocalStore? store, SettingsTab initialTab = SettingsTab.service}) =>
    MaterialApp(
      theme: AppTheme.dark,
      home: SettingsPage(
        baseUrl: 'http://127.0.0.1:1',
        repository: repo,
        store: store,
        initialTab: initialTab,
      ),
    );

void main() {
  testWidgets('设置模块：默认展示服务配置与环境状态', (tester) async {
    final repo = _FakeSettingsRepo()..savedToken = 'secret-abcd1234';
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();

    expect(find.text('SETTINGS / 设置'), findsOneWidget);
    expect(find.text('环境状态'), findsOneWidget);
    expect(find.text('服务连接'), findsWidgets);
    expect(find.text('服务配置'), findsOneWidget);
    expect(find.text('数据管理'), findsOneWidget);
    expect(find.text('Tushare'), findsWidgets);
    expect(find.text('大模型'), findsWidgets);
    expect(find.text('偏好与关于'), findsOneWidget);
    expect(find.textContaining('已配置 ••••1234'), findsOneWidget);
    expect(find.text('哨兵 Sentinel v1.0.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置 · 大模型：显示已保存配置并保存新的模型参数', (tester) async {
    final repo = _FakeSettingsRepo()
      ..savedBase = 'https://api.example.com/v1'
      ..savedModel = 'gpt-4o-mini'
      ..savedKey = 'sk-old';
    await tester.pumpWidget(_host(repo, initialTab: SettingsTab.llm));
    await tester.pumpAndSettle();

    expect(find.text('OpenAI 兼容接口'), findsOneWidget);
    expect(find.text('https://api.example.com/v1'), findsWidgets);
    expect(find.text('gpt-4o-mini'), findsWidgets);
    expect(find.textContaining('已保存 API Key'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(2), 'sk-new-key');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(repo.savedKey, 'sk-new-key');
    expect(repo.savedModel, 'gpt-4o-mini');
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置 · 大模型：国产预设一键填入，切换后清空密钥，可测试连接', (tester) async {
    final repo = _FakeSettingsRepo();
    await tester.pumpWidget(_host(repo, initialTab: SettingsTab.llm));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ChoiceChip, 'DeepSeek'));
    await tester.pumpAndSettle();

    TextField fieldAt(int index) =>
        tester.widget<TextField>(find.byType(TextField).at(index));
    expect(fieldAt(0).controller!.text, 'https://api.deepseek.com');
    expect(fieldAt(1).controller!.text, 'deepseek-flash');
    expect(fieldAt(2).controller!.text, isEmpty);

    await tester.enterText(find.byType(TextField).at(2), 'sk-deepseek');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repo.savedBase, 'https://api.deepseek.com');
    expect(repo.savedModel, 'deepseek-flash');
    expect(repo.savedKey, 'sk-deepseek');

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '智谱 GLM'));
    await tester.tap(find.widgetWithText(ChoiceChip, '智谱 GLM'));
    await tester.pumpAndSettle();
    expect(fieldAt(0).controller!.text, 'https://open.bigmodel.cn/api/paas/v4/');
    expect(fieldAt(1).controller!.text, 'glm-5.4');
    expect(fieldAt(2).controller!.text, isEmpty);
    expect(find.textContaining('glm-4.7-flash'), findsOneWidget);

    // 保存后「测试连接」可用，并展示模型回复与耗时
    await tester.enterText(find.byType(TextField).at(2), 'sk-zhipu');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('测试连接'));
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.textContaining('连接成功'), findsOneWidget);
    expect(find.textContaining('320 ms'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置 · Tushare：保存 Token 并验证，刷新行业分类', (tester) async {
    final repo = _FakeSettingsRepo();
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();
    await _tapTab(tester, 'Tushare');

    expect(find.text('Tushare Token'), findsWidgets);
    expect(find.text('行业分类缓存'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'tok-xyz-9876');
    await tester.ensureVisible(find.text('保存 Token'));
    await tester.tap(find.text('保存 Token'));
    await tester.pumpAndSettle();
    expect(repo.savedToken, 'tok-xyz-9876');

    await tester.ensureVisible(find.text('验证 Token'));
    await tester.tap(find.text('验证 Token'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Token 可用'), findsOneWidget);

    await tester.ensureVisible(find.text('刷新行业分类'));
    await tester.tap(find.text('刷新行业分类'));
    await tester.pumpAndSettle();
    expect(repo.industryRefreshed, isTrue);
    expect(find.textContaining('覆盖 5,781 只股票'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置 · 数据管理：概况、补拉与清理缓存', (tester) async {
    final repo = _FakeSettingsRepo()..savedToken = 'tok-1234';
    await tester.pumpWidget(_host(repo, initialTab: SettingsTab.data));
    await tester.pumpAndSettle();

    expect(find.text('本地行情数据'), findsOneWidget);
    expect(find.textContaining('2025-01-02 ~ 2026-12-18'), findsOneWidget);
    expect(find.text('补拉历史数据'), findsOneWidget);
    expect(find.text('2025'), findsOneWidget);
    expect(find.text('2026'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '3 年'));
    await tester.tap(find.widgetWithText(ChoiceChip, '3 年'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('开始拉取'));
    await tester.tap(find.text('开始拉取'));
    await tester.pump();
    expect(repo.pulledYears, 3);
    expect(repo.pulledStart, isNull);

    // 2 秒后轮询到 done，定时器被取消并刷新概况
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('完成，新增 3 个交易日'), findsOneWidget);

    await tester.ensureVisible(find.text('清理缓存'));
    await tester.tap(find.text('清理缓存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清理'));
    await tester.pumpAndSettle();
    expect(repo.cacheCleared, isTrue);
    expect(find.textContaining('已清理 1 个缓存文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置 · 偏好：切换启动默认页并保存到本机', (tester) async {
    SharedPreferences.setMockInitialValues({'ui.startPage': '2'});
    final store = await LocalStore.create();
    final repo = _FakeSettingsRepo();
    await tester.pumpWidget(
        _host(repo, store: store, initialTab: SettingsTab.general));
    await tester.pumpAndSettle();

    expect(find.text('界面偏好'), findsWidgets);
    expect(find.textContaining('当前默认打开「打板」'), findsOneWidget);

    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '大盘情绪'));
    await tester.tap(find.widgetWithText(ChoiceChip, '大盘情绪'));
    await tester.pumpAndSettle();
    expect(store.readString('ui.startPage'), '3');
    expect(find.textContaining('下次启动将默认打开「大盘情绪」'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置 · Tushare：实测权限档位、接口清单与权限说明', (tester) async {
    final repo = _FakeSettingsRepo()..savedToken = 'tok-abcd1234';
    await tester.pumpWidget(
        _host(repo, initialTab: SettingsTab.tushare));
    await tester.pumpAndSettle();

    expect(find.text('当前权限（接口实测）'), findsOneWidget);
    expect(find.text('Tushare 有哪些数据权限'), findsOneWidget);
    expect(repo.permissionCalls, 0);

    await tester.ensureVisible(find.text('检测权限'));
    await tester.tap(find.text('检测权限'));
    await tester.pumpAndSettle();
    expect(repo.permissionCalls, 1);
    expect(repo.permissionRefresh, isFalse);
    expect(find.text('无法由接口推断，请到官网权限中心查看'), findsOneWidget);
    expect(find.text('一、积分接口（达到门槛即可调）'), findsOneWidget);
    expect(find.text('二、独立权限（与积分无关，分别开通）'), findsOneWidget);
    expect(find.textContaining('日线行情（门槛 120 起）'), findsOneWidget);
    expect(find.textContaining('新闻资讯（门槛 单独开通）'), findsOneWidget);
    expect(find.text('未拉到数据'), findsNWidgets(2));
    // 分时三项独立展示：历史 / 实时分时「限频未取到」，实时分钟「未拉到数据」
    expect(find.text('限频未取到'), findsNWidgets(2));
    expect(find.textContaining('历史分时（stk_mins）（门槛 单独开通）'), findsOneWidget);
    expect(find.textContaining('实时分时（rt_min）（门槛 单独开通）'), findsOneWidget);
    expect(find.textContaining('实时分钟（rt_k）（门槛 单独开通）'), findsOneWidget);

    // 重新检测会强制跳过 15 分钟缓存
    await tester.ensureVisible(find.text('重新检测'));
    await tester.tap(find.text('重新检测'));
    await tester.pumpAndSettle();
    expect(repo.permissionCalls, 2);
    expect(repo.permissionRefresh, isTrue);

    // 权限说明：积分档、独立权限、本系统用到的接口与官方链接
    await tester.ensureVisible(find.text('展开说明'));
    await tester.tap(find.text('展开说明'));
    await tester.pumpAndSettle();
    expect(find.text('120'), findsOneWidget);
    expect(find.text('15000 以上'), findsOneWidget);
    expect(find.text('¥1500/年'), findsOneWidget);
    expect(find.textContaining('集合竞价（¥500/年）'), findsOneWidget);
    expect(find.textContaining('判定口径'), findsOneWidget);
    expect(find.textContaining('实测拉到 5575 行数据'), findsWidgets);
    expect(find.textContaining('本系统实际用到哪些'), findsOneWidget);
    expect(find.text('https://tushare.pro/document/1?doc_id=290'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
