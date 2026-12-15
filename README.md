# AI错题本 (AI Wrong Notebook)

一款面向学生的智能错题管理应用，把拍题、解析、保存、追问和练习串成完整学习闭环。

> 本项目基于 [tjunsh/ai-wrong-notebook](https://github.com/tjunsh/ai-wrong-notebook)（MIT）改造，
> 由 [xwang-Anan/AI-Wrong-Notebook](https://github.com/xwang-Anan/AI-Wrong-Notebook) 维护，
> 新增 DeepSeek API 接入、BOOX Tab10C Pro 彩色墨水屏显示优化、知识点体系与学习地图等能力。

<p align="center">
  <a href="https://github.com/xwang-Anan/AI-Wrong-Notebook/actions/workflows/ci.yml">
    <img src="https://github.com/xwang-Anan/AI-Wrong-Notebook/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status" />
  </a>
  <a href="https://github.com/xwang-Anan/AI-Wrong-Notebook/actions/workflows/release.yml">
    <img src="https://github.com/xwang-Anan/AI-Wrong-Notebook/actions/workflows/release.yml/badge.svg" alt="Release status" />
  </a>
  <a href="https://github.com/xwang-Anan/AI-Wrong-Notebook/releases/latest">
    <img src="https://img.shields.io/github/v/release/xwang-Anan/AI-Wrong-Notebook?display_name=tag&sort=semver" alt="Latest release" />
  </a>
  <img src="https://img.shields.io/badge/platform-Android-3ddc84?logo=android&logoColor=white" alt="Android" />
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Dart-0175C2?logo=dart&logoColor=white" alt="Dart" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/license-MIT-3da639" alt="MIT License" />
  </a>
</p>

## 功能特性

### 核心功能
- **拍照录题** - 使用相机或相册快速录入错题，支持框选裁剪
- **AI 视觉分析** - AI 直接分析错题图片，识别科目、题干、答案、关键步骤、错因和知识点
- **连续扫题与排队解析** - 当前题解析中仍可继续拍题；任务在后台按顺序处理，避免并发请求和重复消耗
- **多题逐题解析** - 一张图片中的独立题目分别解析、分别保存，避免不同题目的答案和知识点混在一起
- **失败题单独重试** - 多题中某一题失败时，已成功题保持不变；可在原结果页只重试失败题
- **保存或放弃** - 解析后可选择保存到错题本或直接放弃；部分成功时只允许保存已经解析成功的题目
- **AI 自动打标** - 自动生成短标签（如"压强"、"力学"）和详细知识点
- **AI 追问** - 在已保存错题详情中继续提问，追问记录随题目保存
- **举一反三** - 根据错题生成针对性练习，完成一轮后可继续生成新题
- **间隔复习** - 基于记忆曲线安排复习计划
- **学习统计** - 掌握进度可视化（柱状图 + 统计卡片）

### v1.0.0 更新（DeepSeek + BOOX Tab10C Pro 墨水屏）
- **DeepSeek API 接入** - 预设 DeepSeek 服务商（`deepseek-flash` / `deepseek-v4-pro`，OpenAI 兼容接口），支持思考模式开关与推理强度、生成参数设置，保留自定义 OpenAI 兼容接口。
- **彩色墨水屏显示优化** - 墨水屏主题（白底黑字、无连续动画、高对比边框、无阴影/动态图表），显示设置（墨水屏模式、增强图片、文字缩放、字号四档）；正文 18sp、题干 21sp、选项 20sp、原文 19sp/行高 1.7。
- **BOOX Tab10C Pro 布局** - 宽 ≥840dp 时使用左侧导航、首页 2/3 列卡片、错题本/学习地图左侧章节树 + 右侧题目、题目详情左右 46/54 分栏、设置双栏；竖屏下错题/学习地图/材料题详情支持「章节/题目」「原文/题目/解析」分段切换。
- **阅读材料题与小问** - 支持连续拍多页原文（多页排序/删除/旋转/补拍/选已有材料/OCR 复用）、材料与小问成组保存；组卷、预览、做卷、判分将材料与小问作为原子题组不拆散，举一反三区分「基于同原文换问法」与「新材料新题」。
- **知识点体系与学习地图** - 内置 12 科 4,412 个知识点、7,068 条先修关系、17,816 道种子题的课程知识点体系（CC BY-NC 4.0，可按版本升级与别名迁移），支持学习地图、节点管理、AI 候选知识点分类与导入校对。
- **完整学习闭环** - 学生档案与学年推算、导入校对幂等任务、先修诊断、薄弱点排行、追问修正回写解析、A/B 平行卷与章节诊断卷、种子题优先举一反三、备份导出/恢复（不含 API Key 与 AI 配置）。
- **质量** - `flutter analyze` 0 error / 0 warning，`flutter test` 527 通过 / 4 跳过 / 0 失败。

### 基础版本更新（继承自上游）
- **严格任务队列** - 连续扫描多张图片时，AI 请求按顺序执行；用户可以离开解析页继续录题，不会并发消耗多个请求。
- **多题结果可补全** - 部分成功的扫描结果保留在同一张任务卡中，失败题可逐题重试，不会产生重复任务或重复解析成功题。
- **结果更可控** - 未保存的扫描结果可直接放弃；保存时会过滤失败题，并在部分成功时要求确认。
- **配置向导优化** - 可选择服务商预设自动填写 Base URL，获取可用模型后选择模型，并在保存前测试连接；仍支持自定义 OpenAI 兼容接口。
- **本地任务维护** - 支持导出失败日志、清理历史任务和一键清空本地题库及排队任务。

### 用户界面
- Material Design 3 设计语言
- 支持浅色模式 / 深色模式 / 跟随系统
- 流畅的页面切换动画

## 技术栈

| 分类 | 技术 |
|------|------|
| 框架 | Flutter 3.4+ |
| 状态管理 | Riverpod |
| 路由 | GoRouter |
| 本地数据库 | Drift (SQLite) |
| 轻量存储 | SharedPreferences |
| 网络请求 | Dio |
| 主题方案 | flex_color_scheme |
| 图表 | fl_chart |
| AI 服务 | 兼容 OpenAI 格式 API 的多模态模型 |
| 图片选择 | image_picker |
| 图片裁剪 | image_cropper |
| 数据导入导出 | share_plus + file_picker |
| 本地通知 | flutter_local_notifications |
| 安全存储 | flutter_secure_storage |
| 序列化 | json_annotation + json_serializable |
| ID 生成 | uuid |
| 国际化 | intl |

## 项目结构

```
lib/
├── app/                  # 应用入口、路由、主题
├── common/widgets/       # 通用组件
├── data/                 # 数据层
│   ├── files/           # 文件存储
│   ├── remote/ai/       # AI 分析服务
│   ├── repositories/    # 数据仓库（Drift + SharedPreferences）
│   └── services/        # 服务（拍照、存储、通知等）
├── domain/models/       # 领域模型
└── features/           # 功能模块
    ├── analysis/        # AI 分析（加载 + 结果展示）
    ├── capture/         # 拍照录题（裁剪、预览）
    ├── exercise/        # 举一反三练习
    ├── home/            # 首页
    ├── notebook/        # 错题本（列表 + 详情）
    ├── onboarding/      # 引导页
    ├── review/          # 间隔复习
    └── settings/        # 设置（AI配置、数据管理）
```

## 开发

### 环境要求
- Flutter SDK >= 3.4.0
- Android SDK

### 安装依赖
```bash
flutter pub get
```

### 运行
```bash
flutter run
```

### 构建 APK
```bash
flutter build apk --release
```

发布构建必须使用项目自己的正式签名证书：在本地创建并妥善保管 `android/key.properties` 和签名 keystore（两者均已被 Git 忽略，不应提交到仓库），或通过 GitHub Secrets（`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`、`ANDROID_CERT_SHA256`）注入。若本机没有 `key.properties`，release 构建会回退使用 debug 签名并启用 release 压缩混淆；该产物仅用于本机验证构建，**不能用于对外发布**。

本机生成项目自有正式签名证书（把路径与密码放在仓库之外的安全位置）：

```bash
keytool -genkeypair -v -keystore /path/secure/ai-wrong-notebook-release.jks \
  -alias aiwrongnotebook -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=AI Wrong Notebook, O=xwang-Anan, C=CN"
```

然后创建 `android/key.properties`：

```properties
storePassword=你的store密码
keyPassword=你的key密码
keyAlias=aiwrongnotebook
storeFile=/path/secure/ai-wrong-notebook-release.jks
```

`ANDROID_CERT_SHA256` 用 `keytool -list -v -keystore ... -alias aiwrongnotebook` 输出的证书 SHA-256 指纹（不含冒号或含冒号均可）。

#### 一键构建（Windows，本机离线工具链）

仓库根目录提供 `build_apk.bat`：它会自动使用本机 `.toolchain` 目录中的 Flutter / JDK 17 / Android SDK，并通过 8.3 短路径规避「项目路径含空格导致 Dart 原生资源钩子失败」的问题。

```bat
build_apk.bat
```

构建产物：`build\app\outputs\flutter-apk\app-release.apk`（arm64，BOOX Tab10C Pro 可直接安装）。

CI 的 Android 构建任务会固定使用 JDK 17，并仅生成一个临时的 CI 校验签名证书来验证 release 构建（压缩、混淆、资源裁剪）能够通过；它不是正式发布证书。打 `v*` tag 触发的 Release 流程则使用上面配置的正式签名 secrets，并校验 APK 签名证书 SHA-256 与 `ANDROID_CERT_SHA256` 一致。


### 测试
```bash
flutter test
```

## AI 服务配置

应用支持配置任意 OpenAI 兼容格式的 AI 服务。用于拍照识题的模型必须支持 Vision/图片输入：

1. 进入「设置」→「AI 服务商配置」，选择服务商预设或「自定义」。
2. 预设会自动填写 Base URL 与默认模型；填写 API Key 后可获取模型列表并选择模型。自定义服务可手动填写 Base URL 和模型名称。
3. 点击「保存并测试」，连接通过后即可使用。

不同服务商的模型能力和稳定性不同，请以实际的图片识题测试结果为准。

### DeepSeek

本版本内置 DeepSeek 预设，可直接选择「DeepSeek 官方」：

- Base URL：`https://api.deepseek.com/v1`（OpenAI 兼容格式）
- 默认模型：`deepseek-flash`（支持图片输入，适合拍照识题）；`deepseek-v4-pro` 适合纯文本追问、复习建议等场景
- 在「生成参数」中可开关思考模式并选择推理强度（快速 / 标准 / 更稳）。拍照识题的解析任务默认关闭思考模式以保证速度与输出稳定；追问类请求默认开启。
- 保存并测试时，应用会先做一次连接探测，再保存配置；若返回 401/402/429/5xx，页面会给出对应提示（Key 无效、余额不足、请求过于频繁、服务商繁忙）。

API Key 在 [platform.deepseek.com](https://platform.deepseek.com/api_keys) 创建，密钥形如 `sk-...`，不会上传到除你配置的服务地址以外的任何地方。API Key 只保存在系统加密存储（flutter_secure_storage）中；首次升级会自动把旧版本保存在本地数据库或 SharedPreferences 中的明文 Key 迁移到加密存储并删除全部明文副本。备份、日志和诊断导出不包含 API Key。

## 彩色墨水屏（BOOX Tab10C Pro）适配

应用默认开启「墨屏模式」，也可在「设置」→「外观」→「墨屏与显示」中调整：

- **纯色高对比主题**：白底黑字、深蓝主色，去掉渐变/阴影/半透明，所有卡片和分割线使用 ≥1.5px 实线边框。
- **无动画**：页面切换、列表项、进度指示全部静态化，避免彩色墨水屏刷新残影；列表滚动不显示拉伸光晕。
- **正文放大**：正文基准 15.5sp，默认全局约 1.1 倍，可在显示设置中 0.9–1.6 倍调节。
- **文字优先排版**：数学公式默认以纯文字渲染，不再为每个公式创建 WebView；彩色图表改为黑白/深色实心柱状条。
- **图片增强**：拍照识题的原图与缩略图按屏幕宽度解码（降低内存与刷新压力），学习时可选择高对比滤镜。
- 若你更习惯普通 UI，关闭「墨屏模式」即可恢复彩色主题与动画。

## 鸣谢

感谢 [Dohoya.com](https://www.dohoya.com/sign-up?aff=hiUV)  
感谢 [Vbcode.io](https://vbcode.io/sign-up?aff=lEmu)

对 AI错题本项目的大模型 API 支持。 
本项目的 AI 视觉分析能力基于兼容 OpenAI API 格式的多模态模型，用户可在应用内自行配置 API 地址、API Key 和模型名称。

> 本项目不内置 API Key，也不绑定特定服务商；<br>
> [dohoya.com]和[vbcode.io] 为推荐的大模型 API 服务提供方之一。


## APP 截图
<table>
  <tr>
    <td width="50%"><img width="100%" alt="首页截图" src="https://github.com/user-attachments/assets/e2e6fdd6-4ed8-42c9-b69c-57eaa30d2faa" /></td>
    <td width="50%"><img width="100%" alt="AI 服务配置截图" src="https://github.com/user-attachments/assets/6c4b6d0d-5d11-4d08-86eb-969013aa18c2" /></td>
  </tr>
  <tr>
    <td width="50%"><img width="100%" alt="错题分析截图" src="https://github.com/user-attachments/assets/68a6c5ce-32dc-428d-af4f-b48f98d5eafc" /></td>
    <td width="50%"><img width="100%" alt="练习复习截图" src="https://github.com/user-attachments/assets/3f31dd6d-cd96-4bcf-934a-e183b937b0f5" /></td>
  </tr>
</table>

## Star History

<a href="https://www.star-history.com/?repos=tjunsh%2Fai-wrong-notebook&type=date&legend=bottom-right">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=tjunsh/ai-wrong-notebook&type=date&theme=dark&legend=bottom-right&sealed_token=2lVYUUSKE8Xg32kBXKLor7LPPEricQqczyw-61c4TjLwI8lSK_eOk3jD3MovEhuEyaOv9ZBIaBDZ4X0hXwNB2UXtGtPHBEm8mYBD6xHGCIS7kpQPTB8IP0WvStcKiTnEEVL1PdpOZruKI84VrOxGmXsb8LVwYgmLeP9E6x6kqj8WD6AI7fd2OBc2BAjW" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=tjunsh/ai-wrong-notebook&type=date&legend=bottom-right&sealed_token=2lVYUUSKE8Xg32kBXKLor7LPPEricQqczyw-61c4TjLwI8lSK_eOk3jD3MovEhuEyaOv9ZBIaBDZ4X0hXwNB2UXtGtPHBEm8mYBD6xHGCIS7kpQPTB8IP0WvStcKiTnEEVL1PdpOZruKI84VrOxGmXsb8LVwYgmLeP9E6x6kqj8WD6AI7fd2OBc2BAjW" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=tjunsh/ai-wrong-notebook&type=date&legend=bottom-right&sealed_token=2lVYUUSKE8Xg32kBXKLor7LPPEricQqczyw-61c4TjLwI8lSK_eOk3jD3MovEhuEyaOv9ZBIaBDZ4X0hXwNB2UXtGtPHBEm8mYBD6xHGCIS7kpQPTB8IP0WvStcKiTnEEVL1PdpOZruKI84VrOxGmXsb8LVwYgmLeP9E6x6kqj8WD6AI7fd2OBc2BAjW" />
 </picture>
</a>

## 欢迎大家赞赏和支持

### 请我买点 Token

AI错题本是我利用业余时间，一点点做起来的。

除了写代码，我也会拿真实题目反复测试，看看题目有没有读错、解析能不能讲明白、追问有没有答到点上。

如果这个工具刚好帮到了你，欢迎请我买一点 Token，支持后续开发和测试。

这些支持会用于支付 AI 开发工具的 Token 费用，帮助我继续为大家开发新功能、优化已有功能、修复问题，让这个项目能够持续迭代。

金额随意，量力而行。

赞赏完全自愿，不影响软件使用，也不兑换解题额度或会员权益。

无论是否赞赏，你的使用、反馈和分享，同样是对项目的支持。

谢谢你陪伴 AI错题本继续成长。也欢迎继续带着真实题目和使用感受来找我。

### 微信赞赏

使用微信扫一扫，金额随意！

<a href="docs/assets/wechat-appreciation.jpg">
  <img src="docs/assets/wechat-appreciation.jpg" alt="AI错题本微信赞赏码：请我买点 Token" width="300" />
</a>

### 爱发电

也可以通过 [爱发电赞赏](https://afdian.com/a/tjunsh) 支持本项目。

## License

MIT
