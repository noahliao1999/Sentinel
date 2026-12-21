import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import 'settings_repository.dart';
import 'settings_widgets.dart';

/// Tushare 配置：保存/验证/清除 Token，以及行业分类缓存的刷新。
/// Token 只保存在运行后端的本机数据目录（token.txt，权限 600），不回显明文。
class TushareSettingsSection extends StatefulWidget {
  const TushareSettingsSection({
    super.key,
    required this.repository,
    required this.overview,
    required this.onRefresh,
  });

  final SettingsRepository repository;
  final SettingsOverview overview;
  final Future<void> Function() onRefresh;

  @override
  State<TushareSettingsSection> createState() => _TushareSettingsSectionState();
}

class _TushareSettingsSectionState extends State<TushareSettingsSection> {
  final _token = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  bool _checking = false;
  bool _refreshingIndustry = false;
  bool _checkingPermission = false;
  bool _guideOpen = false;
  String? _error;
  String? _message;
  CheckResult? _check;
  TusharePermission? _permission;

  TushareInfo get _info => widget.overview.tushare;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = _token.text.trim();
    if (value.isEmpty) {
      setState(() => _error = '请填写 Tushare Token');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _message = null;
      _check = null;
    });
    try {
      await widget.repository.saveToken(value);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _token.clear();
        _message = 'Token 已保存，仅存于本机数据目录（权限 600）。';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tushare Token 已保存')),
      );
      await widget.onRefresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _verify() async {
    setState(() {
      _checking = true;
      _error = null;
      _message = null;
      _check = null;
    });
    try {
      final r = await widget.repository
          .checkTushare(token: _token.text.trim());
      if (!mounted) return;
      setState(() {
        _checking = false;
        _check = r;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除 Tushare Token'),
        content: const Text('将删除本机保存的 Tushare Token；已拉取的本地日线不受影响。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.repository.clearToken();
    if (!mounted) return;
    setState(() {
      _token.clear();
      _check = null;
      _error = null;
      _message = 'Token 已清除，历史数据仍保留在本地。';
    });
    await widget.onRefresh();
  }

  /// 权限项列表：统一渲染，积分接口与独立权限各一组。
  List<Widget> _checkRows(List<PermissionCheck> checks) => checks
      .map((c) => Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  c.allowed
                      ? Icons.check_circle_outline
                      : (c.status == 'limited'
                          ? Icons.hourglass_empty
                          : Icons.block_outlined),
                  size: 15,
                  color: c.allowed
                      ? AppColors.down
                      : (c.status == 'limited' ? AppColors.warn : AppColors.muted),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${c.name}（门槛 ${c.minPoints}）',
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.inkSoft)),
                      Text(
                        c.allowed
                            ? '实测拉到 ${c.rows} 行数据'
                            : (c.reason.isEmpty ? '未拉到数据' : c.reason),
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.muted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Text(
                  c.statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    color: c.allowed
                        ? AppColors.down
                        : (c.status == 'limited' ? AppColors.warn : AppColors.muted),
                  ),
                ),
              ],
            ),
          ))
      .toList();

  Future<void> _detectPermission({bool refresh = false}) async {
    setState(() {
      _checkingPermission = true;
      _error = null;
    });
    try {
      final r = await widget.repository.tusharePermission(refresh: refresh);
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _permission = r;
        if (!r.ok) _error = r.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _error = '权限检测失败：$e';
      });
    }
  }

  Future<void> _refreshIndustry() async {
    setState(() {
      _refreshingIndustry = true;
      _error = null;
      _message = null;
    });
    try {
      final count = await widget.repository.refreshIndustry();
      if (!mounted) return;
      setState(() {
        _refreshingIndustry = false;
        _message = '行业分类已刷新，覆盖 ${thousands(count)} 只股票。';
      });
      await widget.onRefresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshingIndustry = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final configured = _info.configured;
    final industry = _info.industry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Tushare Token',
          subtitle: '用于补拉历史日线、刷新行业分类；只保存在本机数据目录，不进 git、不上传外部服务。',
          action: SettingsStatusChip(
            ok: configured,
            okLabel: '已配置',
            badLabel: '未配置',
          ),
          children: [
            SettingsKv(
              label: '当前状态',
              value: configured
                  ? '已保存 ${_info.preview}（不回显明文）'
                  : '尚未保存 Token，补拉数据与刷新行业分类都需要先配置',
            ),
            if (_info.tokenFile.isNotEmpty)
              SettingsKv(label: '保存位置', value: _info.tokenFile, mono: true),
            const SizedBox(height: 6),
            SettingsField(
              'Tushare Token',
              _token,
              obscure: _obscure,
              enabled: !_saving,
              hint: configured
                  ? '已保存 ${_info.preview}；留空保存表示保持原 Token'
                  : '粘贴 Tushare 接口令牌（tushare.pro → 个人主页 → 接口令牌）',
              helper: '验证时优先用输入框里的 Token；输入框为空则验证已保存的 Token。',
              suffix: IconButton(
                icon: Icon(_obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            if (_error != null) ...[
              NoticeBanner(text: _error!, color: AppColors.up),
              const SizedBox(height: 12),
            ],
            if (_message != null) ...[
              NoticeBanner(text: _message!, color: AppColors.down),
              const SizedBox(height: 12),
            ],
            if (_check != null) ...[
              NoticeBanner(
                text: _check!.message,
                color: _check!.ok ? AppColors.down : AppColors.up,
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SettingsPrimaryButton(
                    label: '保存 Token', onPressed: _save, busy: _saving),
                SettingsSecondaryButton(
                  label: '验证 Token',
                  icon: Icons.verified_outlined,
                  onPressed: _verify,
                  busy: _checking,
                ),
                TextButton(
                  onPressed: (_saving || !configured) ? null : _clear,
                  child: const Text('清除 Token'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const SettingsNote(
              '说明：Tushare 200 积分档即可拉取日线；限频或权限不足时会明确报错，不会用假数据填充。',
            ),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '当前权限（接口实测）',
          subtitle: '用当前 Token 请求 14 个代表接口，看实际能拉哪些数据；只报告接口客观结果，不推断积分。',
          action: SettingsSecondaryButton(
            label: _permission == null ? '检测权限' : '重新检测',
            icon: Icons.fact_check_outlined,
            onPressed: (configured && !_checkingPermission)
                ? () => _detectPermission(refresh: _permission != null)
                : null,
            busy: _checkingPermission,
          ),
          children: [
            if (_permission == null)
              const SettingsNote(
                '点右上角「检测权限」开始：只请求少量代表接口，结果缓存 15 分钟；不会回显 Token。',
              )
            else ...[
              SettingsKv(
                label: '积分档位',
                value: _permission!.tierLabel,
              ),
              SettingsKv(
                label: '检测时间',
                value: _permission!.checkedAt.isEmpty
                    ? '—'
                    : _permission!.checkedAt.replaceFirst('T', ' '),
              ),
              NoticeBanner(text: _permission!.message, color: AppColors.down),
              const SizedBox(height: 10),
              const Text('一、积分接口（达到门槛即可调）',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 6),
              ..._checkRows(_permission!.points.isNotEmpty
                  ? _permission!.points
                  : _permission!.checks
                      .where((c) => c.category != 'standalone')
                      .toList()),
              const SizedBox(height: 10),
              const Text('二、独立权限（与积分无关，分别开通）',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 6),
              ..._checkRows(_permission!.standalone.isNotEmpty
                  ? _permission!.standalone
                  : _permission!.checks
                      .where((c) => c.category == 'standalone')
                      .toList()),
              const SizedBox(height: 8),
              SettingsNote(_permission!.note),
              const SizedBox(height: 8),
              SettingsNote(
                '判定口径：用本地最近交易日实测，唯一标准是本次是否真拉到数据行。'
                '返回 0 行或被限频都算「未拉到数据」，不算可用——'
                '限频和没权限对你来说结果一样：一行数据都拿不到。'
                'HTTP 接口没有查积分的 api_name（user 返回 40101），'
                '能否拉到数据也不能反推积分；准确积分请登录官网权限中心查看。'
                '门槛标注取接口文档页现行值（见下方说明），非过时汇总表数字。',
              ),
              const SizedBox(height: 8),
              SettingsNote(
                '分时三项互相独立：历史分时 stk_mins、实时分时 rt_min、实时分钟 rt_k。'
                '显示「限频未取到」表示接口可能已开通，但本次被限频没拉到数据，'
                '不能当作可用；可错开频次窗口后重新检测。',
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: 'Tushare 有哪些数据权限',
          subtitle: '两类权限：① 按积分门槛开放的常规接口；② 需单独开通的权限（分钟、实时、新闻等）。',
          action: TextButton.icon(
            onPressed: () => setState(() => _guideOpen = !_guideOpen),
            icon: Icon(_guideOpen ? Icons.expand_less : Icons.expand_more, size: 18),
            label: Text(_guideOpen ? '收起' : '展开说明'),
          ),
          children: [
            if (!_guideOpen)
              const SettingsNote(
                '展开可查看积分档位对照、独立权限清单，以及本系统实际用到哪些接口。',
              )
            else ...[
              const Text('一、积分档位（官方《积分与频次权限对应表》）',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 8),
              // 注意：官方表格的「价格（元/年）」是 0/200/500/1000/1500，
              // 不是积分档位；积分档位是 120/2000以上/5000以上/10000以上/15000以上。
              ...const [
                ['120', '50 次/分 · 8000 次/天', '仅非复权日线数据', '0'],
                ['2000 以上', '200 次/分 · 每 API 10 万次/天', '常规数据，按各接口文档的积分门槛', '200'],
                ['5000 以上', '500 次/分 · 常规数据无上限', '常规数据全部开放', '500'],
                ['10000 以上', '500 次/分 · 特色数据 300 次/分', '特色数据（盈利预测、筹码分布、每日胜率、券商金股等）', '1000'],
                ['15000 以上', '500 次/分 · 特色数据无总量限制', '特色数据专属权限与更高频次', '1500'],
              ].map((r) => Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 78,
                          child: Text(r[0],
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.inkSoft)),
                        ),
                        SizedBox(
                          width: 168,
                          child: Text(r[1],
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.muted)),
                        ),
                        Expanded(
                          child: Text(r[2],
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.muted)),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text('¥${r[3]}/年',
                              style: const TextStyle(
                                  fontSize: 10, color: AppColors.muted)),
                        ),
                      ],
                    ),
                  )),
              const SizedBox(height: 6),
              const SettingsNote(
                '注意：官方两份文件数字不一致——汇总表(doc_id=290/108)把限售股解禁、'
                '指数每日指标、期权日线标成 3000/4000/5000，但各接口文档页'
                '(doc_id=160/128/159)现行是 120/2000/2000。本页权限清单采用接口页口径，'
                '所以 2000 积分能调这三个接口是正常的，不是权限异常，'
                '更不是数据造假。10000 积分及以上才开放特色数据。',
              ),
              const SizedBox(height: 12),
              const Text('二、需要单独开通（与积分无关）',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 8),
              const SettingsNote(
                '历史分钟（¥2000/年）、实时分钟（¥1000/月）、实时日线（¥200/月）、'
                '集合竞价（¥500/年）、新闻资讯（¥1000/年）、公告（¥1000/年）、'
                '券商研报（¥500/年）、港股财报 / 美股日线、政策法规库等；'
                '与积分无关，各自独立开通，开通后按各自频次调用。',
              ),
              const SizedBox(height: 12),
              const Text('三、本系统实际用到哪些',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 8),
              const SettingsNote(
                '已用：daily（历史日线）、stock_basic（行业分类）、trade_cal（交易日）、'
                'adj_factor（复权因子）。未用：daily_basic / moneyflow（本地日线不含量比与换手率）、'
                'limit_list_d（涨跌停明细）、新闻资讯。'
                '分时类三个接口（stk_mins 历史分钟 / rt_min 实时分时 / rt_k 实时分钟）权限相互独立，'
                '是否开通以顶部「当前权限（接口实测）」为准；目前系统只用日线，尚未接入分时数据。'
                '积分只决定频次与积分接口门槛，与上述独立权限无关。'
                '当前封板 / 封单信息来自东财公开页面，非实时逐笔。',
              ),
              const SizedBox(height: 10),
              const SettingsKv(label: '官方权限表', value: 'https://tushare.pro/document/1?doc_id=290', mono: true),
              const SettingsKv(label: '接口积分表', value: 'https://tushare.pro/document/1?doc_id=108', mono: true),
              const SettingsKv(label: '权限中心', value: 'https://tushare.pro/weborder/#/permission', mono: true),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '行业分类缓存',
          subtitle: '板块龙头、打板池的行业归属来自 Tushare stock_basic；缓存文件为数据目录下的 industry.csv。',
          action: SettingsStatusChip(
            ok: industry.ready,
            okLabel: '已就绪',
            badLabel: '未刷新',
          ),
          children: [
            SettingsKv(
              label: '缓存状态',
              value: industry.ready
                  ? '已缓存 · ${industry.updatedAt.isEmpty ? '更新时间未知' : industry.updatedAt.replaceFirst('T', ' ')}'
                      ' · ${fileSize(industry.sizeBytes)}'
                  : '尚未刷新行业分类，板块归类可能只显示代码或“未知”',
            ),
            if (industry.file.isNotEmpty)
              SettingsKv(label: '缓存文件', value: industry.file, mono: true),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SettingsSecondaryButton(
                  label: '刷新行业分类',
                  icon: Icons.category_outlined,
                  onPressed: (configured && !_refreshingIndustry)
                      ? _refreshIndustry
                      : null,
                  busy: _refreshingIndustry,
                ),
                if (!configured)
                  const Text('需先保存 Tushare Token',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
