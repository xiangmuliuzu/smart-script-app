# smart-script-app

智能剧本创作平台 Flutter App。功能源码位于 `lib/`，资源由 `pubspec.yaml` 声明，普通测试与设备集成测试分别位于 `test/`、`integration_test/`。

## 依赖与启动

后端环境变量、数据库初始化及启动流程见 [后端 README](../smart-script-backend/README.md)。App 接口与当前后端各业务模块保持一致。

```powershell
flutter pub get
flutter run
```

App 默认连接公司内网 P06 部署 `http://192.168.100.3:1100/api/v1`，模拟器和真机均无需在本机启动后端。构建 Android 时按 `rules.md` 使用 JDK 17。

## 代码入口与创作流程

| 路径 | 用途 |
| --- | --- |
| `lib/main.dart`、`lib/app.dart` | 启动和应用装配。Dart SDK 约束见 [pubspec.yaml](pubspec.yaml) |
| `lib/core/router/` | `route_paths.dart` 定义路径，`app_router.dart` 注册页面。底部入口为书城、任务广场、创作和个人中心 |
| `lib/core/config/app_config.dart`、`lib/core/constants/api_endpoints.dart` | 服务地址、资源地址和接口常量 |
| `lib/features/auth/`、`lib/features/user_center/` | 登录、扫码确认、资料与实名 |
| `lib/features/create/`、`lib/features/ai/` | 作品工作台、蓝图和 AI 记录 |
| `lib/features/trade/`、`lib/features/video/` | 任务与交付、视频生成和合集 |
| `lib/features/update/` | 版本检查、下载与安装 |

`/ai/create` 收集作品设定并生成故事核心、世界规则、人物、物品和人物关系。进入 `/ai/blueprint` 核对资料，确认后取得 `workId`，再到作品工作台生成章节。排查问题时从 `ai_create_page.dart`、`lib/features/create/data/` 和 `lib/features/create/pages/blueprint_page.dart` 跟踪会话。相关请求见[后端联调说明](../smart-script-backend/docs/contracts/README.md)。

## 构建测试安装包

直接构建即可使用服务器统一入口：

```powershell
flutter build apk --debug
```

测试安装包输出到 `build/app/outputs/flutter-apk/app-debug.apk`。切换接口地址后需重新运行或安装新构建的 APK。

## 应用内更新（不上架）

Android 通过 `GET /api/v1/app/version` 查询新版本，按 `versionCode` 比较，最终安装由系统确认。发版前核对[签名](android/SIGNING.md)，按[应用内更新上线清单](docs/应用内更新上线清单.md)发布和验证。

## 本地后端联调

需要连接本机后端时，显式覆盖地址；`10.0.2.2` 只会访问 Android 模拟器所在电脑，真机需改用电脑的局域网 IP。

```powershell
flutter run --dart-define=BASE_URL=http://10.0.2.2:8080/api/v1
```

公开媒体默认仍从 P06 获取。需要读取本机后端资源时，在上述命令末尾加 `--dart-define=MEDIA_BASE_URL=`，让媒体地址回退到接口所在的主机和端口。也可以显式指定媒体站点。签名材料始终使用签发服务地址。

## 校验

```powershell
flutter analyze
flutter test test/auth test/create test/update test/video test/widget_test.dart
```

`test/live/` 要求运行中的后端及 `LIVE_SMS_CODE` 等联调环境变量；其设置要求见测试文件。`integration_test/` 在设备或模拟器上运行。
