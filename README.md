# 有数令牌（Youshu Authenticator）

[![CI](https://github.com/mrsunhui/youshu-authenticator/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/mrsunhui/youshu-authenticator/actions/workflows/ci.yml)

有数令牌是 HarmonyOS 手机上的一款离线 TOTP 两步验证器。令牌密钥保存在本机，验证码也在本机计算；没有账号、没有云同步，应用不申请网络权限。

目前只有 HarmonyOS 手机版，最低运行版本 HarmonyOS 5.0.0（API 12），使用 ArkTS 和 ArkUI 开发。首个版本 `0.1.0 (1)` 已提交华为应用市场审核，正式上架后会在 README 补上应用市场入口。

<p align="center">
  <img src="docs/screenshots/home-focus-light.jpg" width="200" alt="首页（浅色）">
  <img src="docs/screenshots/home-focus-dark.jpg" width="200" alt="首页（深色）">
  <img src="docs/screenshots/add-method-light.jpg" width="200" alt="添加令牌">
  <img src="docs/screenshots/settings-light.jpg" width="200" alt="设置">
</p>
<p align="center"><sub>首页（浅色 / 深色）、添加令牌、设置。更多截图在 <a href="docs/screenshots">docs/screenshots</a>。</sub></p>

## 现在能做什么

- 离线生成 TOTP：支持 SHA-1、SHA-256、SHA-512，6 位或 8 位，刷新周期由令牌参数决定。
- 添加令牌：扫码、从相册选二维码、手动输入 Base32 密钥，或者粘贴 `otpauth://` 链接。
- 从 Google Authenticator 迁移：扫描迁移二维码，批量导入 TOTP 令牌。
- 本地备份：把令牌导出为密码加密的 `.ys2fa` 文件，也可以从备份里恢复。
- 应用锁和隐私保护：使用系统指纹、面容或锁屏密码验证，可调自动锁定时间；界面跟随深浅色主题，窗口开启隐私模式。
- 查找令牌：按服务商或账户名称搜索，点开可以看算法、位数和刷新周期。
- 字体和读屏：跟随系统字号；首页验证码按一组朗读；主要按钮和输入框的可点区域不小于 48×48vp。

手动输入 Base32 密钥时使用默认参数：SHA-1、6 位、30 秒。如果服务要求 SHA-256、SHA-512 或其他参数，请使用二维码或带完整参数的 `otpauth://` 链接。

## 怎么使用

1. 在要绑定的服务里打开两步验证设置，选择“验证器应用”，获取二维码或设置密钥。
2. 在“添加令牌”页扫码，或者手动输入密钥或链接；保存后会在首页显示当前令牌。
3. 把生成的验证码填回服务的设置页面，完成绑定。

验证码依赖设备时间，建议开启系统自动校时。换机或卸载前，先到 **设置 → 导出本地备份** 保存 `.ys2fa` 备份；备份密码至少 12 位，应用不保存它，忘了也无法找回。

## 安全边界

应用不申请 `INTERNET` 权限，没有账号、广告、统计和云同步。隐私声明会交给系统打开，核心功能不依赖网络。

令牌配置保存在 HarmonyOS Asset Store，只有设备解锁后才能访问，不会被系统同步。应用锁默认开启：冷启动、系统锁屏后或离开超过设定时间再回来时，会先走系统身份验证，通过之后才读取令牌。指纹、面容或锁屏密码由系统弹窗处理，应用只收到验证结果，不接触生物特征模板。

主窗口开启了隐私模式，减少截屏和最近任务预览里的泄露。复制验证码后，API 18 及以上的系统会在 60 秒后尝试清空剪贴板；如果期间剪贴板内容被别的应用替换，或者应用进程被强制结束，就不保证还能清除。

`.ys2fa` 备份使用 PBKDF2-HMAC-SHA256（60 万次迭代）派生密钥，再以 AES-256-GCM 加密。备份密码只在导出或恢复时使用，不保存，最少 12 个字符。密码丢了，备份文件就打不开。

## 已知限制

- 只支持基于时间的 TOTP，不支持 HOTP、推送批准或无密码登录。
- 没有云同步。换手机需要通过 `.ys2fa` 备份手动迁移。
- 应用锁可以在设置中关闭；它保护的是应用入口，不能替代系统锁屏。
- 还没有做过独立安全评审。功能测试通过不等于安全审计通过；重要账户请保留服务提供的恢复码，不要只留这一份验证器。
- 目前只支持 HarmonyOS 手机，其他平台还没有适配。

## 本地构建

项目使用 DevEco Studio 26.0.1 Release 和 HarmonyOS SDK 26.0.1，命令行构建还需要 JDK 21。包名是 `cn.sh.youshu.authenticator`，设备类型只声明了手机。

用 DevEco Studio 打开工程，同步完成后在 **文件 → 项目结构 → 项目 → 签名配置** 中为 `default` 产品配置签名，然后运行 `entry`。如果走命令行：

```sh
ohpm install
hvigorw assembleApp --mode project -p product=default -p buildMode=debug --no-daemon
```

发布包把 `buildMode` 改成 `release`。发布证书和 Profile 需要自己准备；`.sign/` 以及 `.p12`、`.cer`、`.p7b` 都在忽略列表里，不要提交。

应用内的隐私声明和撤回同意使用的是 AGC 隐私托管服务。换一套签名或 AGC 项目时，需要重新在 AGC 配置托管协议，否则设置里的“隐私政策”入口会提示未启用。

## 测试

### Node 测试

Node.js 22.15 或更高版本即可，不需要鸿蒙设备：

```sh
node --disable-warning=ExperimentalWarning --import ./tests/arkts-loader.mjs --test tests/otp.test.mjs tests/import.test.mjs tests/policy.test.mjs
```

当前 19 项，覆盖三套 TOTP 算法和 RFC 6238 向量、`otpauth://` 链接、Google 迁移码、备份解析、认证信任级别选择以及剪贴板策略。GitHub Actions 只运行这组 Node 测试。

<details>
<summary>真机 UI 测试（Hypium，7 条）</summary>

测试在 `entry/src/ohosTest`，只作为开发测试模块，不进入发布包。覆盖主题切换与恢复、添加页导航、手动添加（重复检测、搜索、详情、删除）、`otpauth://` 链接、备份导入（错误密码和正确密码）、非法输入拒绝，以及 Google 迁移批量导入。

设备需要保持解锁和亮屏、已完成首次引导、临时关闭应用锁，并使用空令牌库。系统身份验证弹窗不在 UI 测试的处理范围内。测试备份里只有公开的示例密钥，先放到手机的 Download 目录：

```sh
hdc file send tests/fixtures/youshu-ui-import.ys2fa /storage/media/100/local/files/Docs/Download/youshu-ui-import.ys2fa
```

然后构建并运行：

```sh
hvigorw assembleApp --mode project -p product=default -p buildMode=debug --no-daemon
hvigorw assembleHap --mode module -p module=entry@ohosTest -p product=default -p buildMode=debug --no-daemon
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
hdc install -r entry/build/default/outputs/ohosTest/entry-ohosTest-signed.hap
hdc shell aa test -b cn.sh.youshu.authenticator -m entry_test -s unittest /ets/testrunner/OpenHarmonyTestRunner -s timeout 60000
```

测试结束后可以卸载测试模块，并重新打开应用锁：

```sh
hdc shell bm uninstall -n cn.sh.youshu.authenticator -m entry_test
```

如果用例中途失败，可能留下以 `UI Token`、`UI Link`、`UI Migrated` 开头或名为 `Imported Token` 的测试令牌，下次运行前需要先手动删除。

</details>

## 代码结构

不依赖界面的逻辑放在 `entry/src/main/ets/core/`，包括 TOTP、`otpauth://` 和迁移码解析、备份格式、认证与剪贴板策略；系统能力封装在 `platform/`；页面状态主要在 `pages/Index.ets`，可复用的界面组件在 `components/`。Node 测试通过 `tests/arkts-loader.mjs` 直接加载 `core/` 里的纯逻辑，不用启动模拟器。

## 许可与来源

本项目使用 [Apache License 2.0](LICENSE)。最初的工程脚手架来自 [monoplasty/harmony2fa](https://github.com/monoplasty/harmony2fa)，原项目的许可证和 `NOTICE` 都已保留。现在的业务代码、界面设计和品牌素材在这个仓库里独立实现，本项目不是上游项目的官方版本。

## 反馈

有问题、建议或兼容性报告，直接提 Issue 就好。请不要把真实的令牌密钥、验证码、备份文件或备份密码贴到 Issue、日志或截图里；涉及安全问题时，先只描述影响范围，不要公开利用细节和真实数据。
