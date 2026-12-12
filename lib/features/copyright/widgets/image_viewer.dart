/// 版权材料预览：复用印章模块预览能力，并正确解析相对资源地址。
library;

import 'package:flutter/material.dart';

import '../../../core/config/app_config.dart';
import '../../seal/material_preview_page.dart' as seal;

/// 材料预览页面（图片 / txt / PDF 等，与印章审核一致）。
///
/// 后端上传返回的是相对路径 `/profile/upload/...`，必须先
/// [AppConfig.resolveAssetUrl] 再交给预览页，否则 Image.network 会直接失败。
class MaterialPreviewPage extends StatelessWidget {
  const MaterialPreviewPage({
    super.key,
    required this.url,
    required this.filename,
    required this.fileType,
  });

  final String url;
  final String filename;
  final String fileType;

  @override
  Widget build(BuildContext context) {
    return seal.MaterialPreviewPage(
      materialUrl: AppConfig.resolveAssetUrl(url),
      materialName: _previewName(filename, fileType),
    );
  }

  /// 预览类型优先看文件名扩展名；缺失时用 fileType 兜底，供印章预览页识别。
  static String _previewName(String filename, String fileType) {
    if (filename.trim().isNotEmpty) return filename;
    switch (fileType) {
      case 'image':
        return 'image.png';
      case 'pdf':
        return 'document.pdf';
      case 'document':
        return 'document.txt';
      default:
        return '材料预览';
    }
  }
}
