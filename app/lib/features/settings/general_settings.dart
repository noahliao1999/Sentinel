import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import 'settings_repository.dart';
import 'settings_widgets.dart';

/// 偏好与关于：启动默认页（本机保存，下次启动生效）+ 数据来源与风险说明。
class GeneralSettingsSection extends StatefulWidget {
  const GeneralSettingsSection({
    super.key,
    required this.overview,
    required this.store,
  });

  final SettingsOverview overview;
  final LocalStore? store;

  @override
  State<GeneralSettingsSection> createState() => _GeneralSettingsSectionState();
}

class _GeneralSettingsSectionState extends State<GeneralSettingsSection> {
  static const _startPages = ['量化', '板块龙头', '打板', '大盘情绪', '资金管理'];

  int _startPage = 0;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _startPage = _readStartPage();
  }

  int _readStartPage() {
    final raw = widget.store?.readString('ui.startPage');
    final idx = int.tryParse(raw ?? '') ?? 0;
    return (idx >= 0 && idx < _startPages.length) ? idx : 0;
  }

  Future<void> _selectStartPage(int idx) async {
    setState(() {
      _startPage = idx;
      _saved = false;
    });
    final store = widget.store;
    if (store == null) return;
    await store.writeString('ui.startPage', '$idx');
    if (!mounted) return;
    setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    final svc = widget.overview.service;
    final ts = widget.overview.tushare;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: '界面偏好',
          subtitle: '仅保存在本机，下次启动 App 时生效。',
          children: [
            if (widget.store == null)
              const SettingsNote('当前从其它页面进入：启动默认页请在左侧导航「设置」中修改。')
            else ...[
              const Text('启动默认页',
                  style: TextStyle(
                      fontSize: 12,
                      color: AppColors.inkSoft,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < _startPages.length; i++)
                    ChoiceChip(
                      label: Text(_startPages[i]),
                      selected: _startPage == i,
                      onSelected: (_) => _selectStartPage(i),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SettingsNote(_saved
                  ? '已保存：下次启动将默认打开「${_startPages[_startPage]}」。'
                  : '当前默认打开「${_startPages[_startPage]}」。'),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '配置存放位置',
          subtitle: '全部配置只保存在运行服务的这台电脑上（数据目录下），不进 git、不上传外部服务。',
          children: [
            SettingsKv(label: '数据目录', value: svc.dataDir, mono: true),
            SettingsKv(label: 'Tushare Token', value: ts.tokenFile, mono: true),
            SettingsKv(
                label: '大模型配置',
                value: widget.overview.llmFile,
                mono: true),
            SettingsKv(
                label: '界面偏好',
                value: '本机应用偏好（shared_preferences，键名 ui.startPage / server.baseUrl）'),
            const SizedBox(height: 4),
            const SettingsNote('密钥文件权限为 600（仅当前用户可读写）；接口只回传脱敏预览，不回显明文。'),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '关于与说明',
          subtitle: '${svc.name} v${svc.version} · 仅供研究，不构成投资建议',
          children: [
            const SettingsKv(
              label: '数据来源',
              value: '日线与行业分类来自 Tushare（你自备 Token 拉取到本地）；'
                  '打板榜单、指数/资金流/美债与公开资讯来自东方财富等公开接口；'
                  '所有统计按目标日及之前数据计算，不是实时行情。',
            ),
            const SettingsKv(
              label: 'AI 说明',
              value: 'AI 研判与宏观解读由你自配的 OpenAI 兼容模型生成，只把本地统计与公开资讯发给该接口；'
                  '模型输出可能出错，仅作研究参考。',
            ),
            const SettingsKv(
              label: '风险提示',
              value: '历史概率是经验频率而非预测；涨停/涨跌分布、市场温度、出手胜率等指标均不构成投资建议，'
                  '盈亏由你自己负责。',
            ),
            const SettingsKv(
              label: '使用说明',
              value: '后端不常驻托管：需要时在项目根目录执行 ./restart.sh 启动；'
                  '拉取数据、配置 Token 与模型都在本「设置」模块完成。',
            ),
          ],
        ),
      ],
    );
  }
}
