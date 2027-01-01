# 有数令牌（Youshu Authenticator）

有数令牌（Youshu Authenticator）是一款面向 HarmonyOS 5.0 及以上手机的离线 TOTP 两步验证器，使用 ArkTS 和 ArkUI 开发。

本项目的产品目标是对齐开源项目 [harmony2fa](https://github.com/monoplasty/harmony2fa)（Apache-2.0）当前版本的功能；业务源码、界面和品牌素材均为有数令牌（Youshu Authenticator）独立实现。**它尚未作为正式发行版发布**，正式上架前还需要完成安全加固、完整测试和独立评审。界面预览见 `docs/screenshots/`。

## 当前状态

- 已具备：TOTP 生成（SHA-1/SHA-256/SHA-512，6/8 位，自定义周期）、二维码和手动密钥添加、Google Authenticator 迁移、密码加密的本地备份与恢复、HarmonyOS Asset Store 密钥存储、首次使用引导、系统身份验证应用锁、窗口隐私模式。
- 待完成：导入导出等更多 UI 流程与自托管设备 CI、上架合规材料、独立安全评审。
- 已使用 DevEco Studio 26.0.1 的 SDK 和 hvigor 完成 debug/release 的 APP 构建，并通过 19 项 Node 测试和 7 条真机 Hypium UI 流程测试；调试自动签名已配置（`.sign/` 不提交），已在 HarmonyOS 真机上验证主要交互流程，正式上架尚未完成。

## 功能

- **离线生成验证码**：支持 SHA-1、SHA-256、SHA-512 和 6 位或 8 位 TOTP，显示刷新倒计时，可复制当前验证码；在 API 18 及以上设备上，复制后 60 秒自动清除（若剪贴板未被其他内容替换；应用进程被强制结束时无法保证）。
- **令牌列表**：添加或导入令牌后，自动定位到新添加的当前令牌。
- **首次使用引导**：首次安装后在加载令牌前说明应用边界、备份与恢复责任；点击“开始使用”后通过系统身份验证启用应用锁。
- **应用锁**：默认开启。冷启动、系统锁屏后或离开应用超时返回时调用系统用户认证（指纹、面容或锁屏密码）；锁屏时会立即清除内存中的令牌状态。开启或关闭应用锁也需再次验证；验证通过前不加载令牌。设备上所有可用认证方式都支持 ATL3 时自动使用 ATL3，否则使用 ATL2，确保不丢失已支持的认证方式。从应用内打开的系统扫码器、文件选择器（含导出备份的保存位置）视为当前操作，不计入自动锁定时间。可在设置中关闭应用锁或调整自动锁定时间。
- **扫码或手动添加**：支持扫描二维码、从相册选择二维码，也可以手动输入 Base32 设置密钥或粘贴 `otpauth://totp/` 链接。手输密钥默认使用 SHA-1、6 位验证码、每 30 秒刷新。
- **迁移 Google Authenticator 账户**：在“添加令牌”页选择 Google Authenticator 迁移，扫描迁移二维码批量导入 TOTP 账户。
- **本地备份和恢复**：在设置中通过系统身份验证后将全部账户导出为密码加密的 `.ys2fa` 文件，或选择备份文件并输入密码恢复。首次添加令牌后会提示导出备份，设置页显示上次成功导出的时间。
- **本地账户管理**：支持按服务商或账户名称搜索、删除账户和切换明暗主题。账户信息和设置密钥加密存放于本机 HarmonyOS Asset Store。
- **字体、读屏与触控**：界面跟随系统字体大小，最大放大 1.75 倍；首次引导和锁定页的说明正文限制为 1.15 倍，以保持既定分行。首页当前验证码合并为一个读屏节点。主要按钮、输入框、搜索框和应用锁开关的点击热区至少为 48×48vp（视觉尺寸不变）。

## 绑定账户

1. 在要绑定的服务中打开两步验证设置，选择验证器应用，获取设置二维码或密钥。
2. 在本应用中选择 **扫描二维码** 或 **手动添加**，保存账户。
3. 把生成的验证码填回服务的设置页面，完成绑定。

验证码依赖设备时间，建议开启系统自动校时。当前版本仅支持基于时间的 TOTP，不支持 HOTP。

## 迁移与备份

- **从 Google Authenticator 导入**：打开「添加令牌 → Google Authenticator 迁移」，扫描迁移二维码，逐张确认导入。
- **本地导出**：打开「设置 → 导出本地备份」，先完成系统身份验证，再设置至少 12 个字符的备份密码，保存 `.ys2fa` 文件。导出成功后，设置页的导出入口会显示上次导出时间。
- **本地恢复**：打开「设置 → 导入本地备份」，选择备份文件并输入密码，核对账户后确认导入。

换机或卸载前，请保管好备份文件、备份密码和各服务的恢复码。

备份格式为独立的 `.ys2fa` 版本化格式，不读取上游 `.h2fa` 备份。

## 鸿蒙构建

项目最低兼容 HarmonyOS 5.0.0（API 12），目标 SDK 为 26.0.1。请使用配套的 [DevEco Studio 26.0.1 Release 和 HarmonyOS SDK](https://developer.huawei.com/consumer/cn/doc/harmonyos-releases/deveco-studio-new-features-2601)。

1. 用 DevEco Studio 打开本目录，等待工程同步完成。
2. 打开 **File → Project Structure → Project → Signing Configs**，为 `default` 产品配置签名。
3. 启动 HarmonyOS 手机模拟器，或连接已开启 USB 调试的鸿蒙手机，选择 `entry` 并点击 **Run**。
4. 打包时使用 **Build → Build Hap(s)/APP(s)**。命令行构建可参考 [华为命令行构建指南](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-command-line-building-app/)，需要 DevEco Command Line Tools 和 JDK 21。

正式发布前，请配置与包名 `cn.sh.youshu.authenticator` 匹配的发布证书和 Profile。

DevEco 自动生成的签名配置保存在 `.sign/sign-config.json5`，其中包含签名密码，已加入 `.gitignore`。

## Node 自动化测试

在项目根目录使用 Node.js 22.15 或更高版本运行 TOTP、设置链接、迁移码、备份解析，以及认证信任级别和剪贴板策略测试：

```sh
node --disable-warning=ExperimentalWarning --import ./tests/arkts-loader.mjs --test tests/otp.test.mjs tests/import.test.mjs tests/policy.test.mjs
```

参考 [RFC 6238](https://www.rfc-editor.org/rfc/rfc6238) 和 [Google Key URI Format](https://github.com/google/google-authenticator/wiki/Key-Uri-Format)。

`.github/workflows/ci.yml` 在 GitHub 推送和拉取请求时自动运行上述 Node 测试；公开仓库使用 GitHub 托管 runner。HarmonyOS 构建和真机 UI 测试无法运行在 GitHub 托管 runner 上，需要在安装 DevEco Studio、连接测试设备并配置自托管 runner 后单独接入。

## UI 自动化测试

`entry/src/ohosTest` 使用官方测试框架 `@ohos/hypium`（Apache-2.0，仅开发依赖，不进入发布包）。当前包含七条真机 UI 流程测试：进入设置页并验证明暗主题往返切换与恢复；进入添加令牌页并导航到 Google 迁移页后返回；通过手动输入添加令牌（校验首次备份提醒、令牌库搜索过滤与恢复，以及令牌详情中的算法、位数、周期），重复添加同一令牌会被跳过且只保留一条记录，最后从令牌详情删除；输入 `otpauth://` 设置链接添加 SHA-512、8 位、60 秒令牌，校验确认导入页和令牌详情后删除；从系统文件选择器选择加密备份，先用错误密码确认无法解密，再输入正确密码解密导入，校验详情后删除；输入非法 Base32 密钥或 HOTP 设置链接会显示错误且不保存令牌；输入 Google Authenticator 迁移码批量导入两枚不同算法和位数的令牌，在令牌库逐条校验后删除。

测试设备需保持解锁并点亮屏幕、已完成首次引导、临时关闭应用锁，并使用空的令牌库；系统身份验证面板不由 UI 测试自动处理。导入用例还需要设备共享 Download 目录中的测试备份，按下面命令先推送一次（仅含公开示例密钥和测试密码）：

```sh
hdc file send tests/fixtures/youshu-ui-import.ys2fa /storage/media/100/local/files/Docs/Download/youshu-ui-import.ys2fa
```

在项目根目录执行：

```sh
ohpm install
hvigorw assembleApp --mode project -p product=default -p buildMode=debug --no-daemon
hvigorw assembleHap --mode module -p module=entry@ohosTest -p product=default -p buildMode=debug --no-daemon
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
hdc install -r entry/build/default/outputs/ohosTest/entry-ohosTest-signed.hap
hdc shell aa test -b cn.sh.youshu.authenticator -m entry_test -s unittest /ets/testrunner/OpenHarmonyTestRunner -s timeout 60000
```

测试通过时输出 `OHOS_REPORT_RESULT: stream=Tests run: 7, Failure: 0, Error: 0, Pass: 7`。测试结束后可卸载测试模块并重新开启应用锁：

```sh
hdc shell bm uninstall -n cn.sh.youshu.authenticator -m entry_test
```

若用例中途失败，可能残留以 `UI Token`、`UI Link`、`UI Migrated` 开头或名为 `Imported Token` 的测试令牌，需要在设备上手动删除后再运行。

## 与上游的关系

本项目初始工程脚手架来自 [monoplasty/harmony2fa](https://github.com/monoplasty/harmony2fa)，遵循 Apache License 2.0，许可和来源声明保留在 `LICENSE` 和 `NOTICE` 中。业务源码、界面设计和品牌素材为独立实现。

## 许可证

本项目采用 [Apache License 2.0](LICENSE)。
