enum SuperResolutionMode {
  off(
    storageValue: 1,
    label: '关闭',
    description: '默认禁用超分辨率',
  ),
  efficiency(
    storageValue: 2,
    label: '效率档',
    description: '默认启用基于Anime4K的超分辨率 (效率优先)',
  ),
  quality(
    storageValue: 3,
    label: '质量档',
    description: '默认启用基于Anime4K的超分辨率 (质量优先)',
  ),
  computeEfficiency(
    storageValue: 5,
    label: '计算着色器效率档',
    description: 'Anime4K Compute Shader，移动端自动使用 Mobile 版',
  ),
  computeQuality(
    storageValue: 6,
    label: '计算着色器质量档',
    description: 'Anime4K Compute Shader 质量优先，移动端自动使用 Mobile 版',
  ),
  liveAction(
    storageValue: 4,
    label: '真人档',
    description:
        '关闭 Anime4K，改用高质量缩放 + 去色带。Anime4K 是为动画线条设计的，'
        '放真人影视上会让边缘过锐、画面发脏，真人请选这一档',
  );

  const SuperResolutionMode({
    required this.storageValue,
    required this.label,
    required this.description,
  });

  final int storageValue;
  final String label;
  final String description;

  static SuperResolutionMode fromStorageValue(int value) {
    return SuperResolutionMode.values.firstWhere(
      (mode) => mode.storageValue == value,
      orElse: () => SuperResolutionMode.off,
    );
  }
}
