/// 作品角色与预置动漫头像模型。
///
/// 对应后端：
///   - [WorkCharacter] ← AppWorkCharacterDto（sys_work_character）
///   - [AvatarPreset]  ← SysAvatarPreset（sys_avatar_preset）
///
/// 头像地址统一经 [AppConfig.resolveAssetUrl] 解析：预置头像指向只读图片接口，
/// 上传头像指向 /profile 存储，二者都可能是站内相对路径。
library;

import '../../../core/config/app_config.dart';

String _text(dynamic value) => value == null ? '' : value.toString();

int _int(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

/// 作品人物（头像绑定的权威载体）。
class WorkCharacter {
  const WorkCharacter({
    required this.characterId,
    this.name = '',
    this.alias = '',
    this.roleType = '',
    this.intro = '',
    this.avatarUrl = '',
    this.avatarSource = '',
  });

  final int characterId;
  final String name;
  final String alias;

  /// 主角 / 配角 / 反派；可空。
  final String roleType;

  /// 人物简介：台账导入时取自「姓名：」后的描述，作者可编辑。
  final String intro;

  /// 头像地址；空表示未设置。
  final String avatarUrl;

  /// preset / upload。
  final String avatarSource;

  bool get hasAvatar => avatarUrl.isNotEmpty;

  /// 列表第二行的身份摘要：优先角色类型，其次别名。
  String get roleLabel {
    if (roleType.isNotEmpty) return roleType;
    return alias;
  }

  factory WorkCharacter.fromJson(Map<String, dynamic> json) => WorkCharacter(
        characterId: _int(json['characterId']),
        name: _text(json['name']),
        alias: _text(json['alias']),
        roleType: _text(json['roleType']),
        intro: _text(json['intro']),
        avatarUrl: AppConfig.resolveAssetUrl(_text(json['avatarUrl'])),
        avatarSource: _text(json['avatarSource']),
      );
}

/// 预置动漫头像。
class AvatarPreset {
  const AvatarPreset({
    required this.presetId,
    this.code = '',
    this.name = '',
    this.category = '',
    this.url = '',
  });

  final int presetId;
  final String code;
  final String name;

  /// gufeng 古风 / xiaoyuan 校园 / xuanhuan 玄幻。
  final String category;
  final String url;

  factory AvatarPreset.fromJson(Map<String, dynamic> json) => AvatarPreset(
        presetId: _int(json['presetId']),
        code: _text(json['code']),
        name: _text(json['name']),
        category: _text(json['category']),
        url: AppConfig.resolveAssetUrl(_text(json['url'])),
      );
}
