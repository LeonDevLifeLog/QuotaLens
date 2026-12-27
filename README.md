# 余量 QuotaLens

**余量**是一款面向 **HarmonyOS PC（`2in1`，API 26）** 的非官方 Codex 订阅额度查看器。在主窗口、悬浮窗或桌面卡片上，可以查看各额度周期的剩余百分比和重置时间。

它只显示当前账号返回的 **Codex 订阅额度**，不汇总 ChatGPT 各模型的使用上限，也不查询 OpenAI API 余额。

## 界面预览

以下图片均为合成的布局预览，并非真机截图，数据仅作示例。

![余量主页面布局预览](preview/overview.png)

![余量桌面卡片布局示例](preview/widgets.png)

### 双周期卡片与悬浮窗

2×2 卡片同时显示两个周期的剩余进度，2×4 卡片左右分栏，每栏展示一个周期。悬浮窗折叠后，仅用颜色突出余量偏低的周期。

| 浅色模式（点击放大） | 深色模式（点击放大） |
| :---: | :---: |
| [![浅色双周期卡片与悬浮窗](preview/dual-widgets-light.png)](preview/dual-widgets-light.png) | [![深色双周期卡片与悬浮窗](preview/dual-widgets-dark.png)](preview/dual-widgets-dark.png) |

## 自行构建

1. 安装 DevEco Studio 和 HarmonyOS API 26 SDK，确保本机命令行可用 `ohpm` 和 `hvigorw`。以下命令均在项目根目录执行。
2. 首次构建时，从 [配置模板](build-profile.json5.example) 创建本地配置并安装依赖。已有配置时跳过复制。

   ```sh
   cp -n build-profile.json5.example build-profile.json5
   ohpm install
   ```

3. 在 DevEco Studio 打开项目，在 **Project Structure → Signing Configs** 中配置自己的签名。模板的签名列表为空，`default` 产品引用名为 `default` 的签名。不要提交本地签名配置、证书或密钥。
4. 在 IDE 中选择 `entry` 和目标设备运行，或用本机工具链构建调试版 HAP：

   ```sh
   hvigorw --mode module -p product=default -p module=entry@default -p buildMode=debug assembleHap
   ```

## 连接 Codex

**推荐：只读授权一个文件。** 在本机终端运行 `codex login`，使用有 Codex 权限的 ChatGPT 账号登录。打开余量，点击「一键连接 Codex」，按系统提示授予 `~/.codex/auth.json` 持久只读权限。无需授权整个目录，也无需另起后台服务。

- **自定义路径或一键授权不可用**：点击「手动选择 auth.json」，选择实际登录文件。默认目录 `.codex` 不可见时，在文件选择器中开启「显示隐藏文件」。
- **兼容旧版 CLI 连接**：展开「其他方式：Codex CLI」，复制启动命令，在本机 zsh 终端检查后执行，再回到余量点击「刷新额度」。此方式需要支持 `app-server` 和 `--ws-token-sha256` 的 Codex CLI。

## 刷新与桌面显示

| 想要的效果 | 操作 |
| --- | --- |
| 随时看一眼 | 从首页打开可折叠的「悬浮窗」，与主窗口共用刷新频率。 |
| 定期更新 | 在「设置 → 刷新频率」选择 30 秒、1 分钟（默认）、5 分钟或 15 分钟。 |
| 只在需要时查询 | 选择「纯手动」，点击刷新才查询，结果同步到卡片。开启托盘驻留也不会自动查询。 |
| 关闭窗口后继续更新 | 开启「系统托盘驻留」。单击托盘图标打开应用，右键可刷新，选择「退出」结束本次驻留。 |
| 添加桌面卡片 | 打开系统「卡片管理」，找到「余量」，选择 2×2 或 2×4。点卡片右上角刷新，点其他区域打开应用。 |

自动刷新模式下，如果两个窗口均已关闭且没有托盘驻留，卡片依赖系统调度，通常约 30 分钟一次。实际更新时间受系统后台策略影响。

## 隐私与撤销授权

- **文件模式**：余量记住授权文件的位置，不缓存登录令牌。查询时只把访问令牌和账号 ID 直接发往 OpenAI 的 `chatgpt.com/backend-api/wham/usage` 内部接口，不经第三方中转，也不上传整个文件。请勿把 `auth.json` 或令牌发给第三方，包括在问题反馈中粘贴。
- **撤销或换路径**：在「设置 → Codex 连接」点击「解除文件授权」并确认。余量会停止读取该文件，不会删除它。更换路径需先解除旧授权；若此前已配对 CLI，解除后会恢复该连接。
- **CLI 模式**：启动命令会在 `127.0.0.1` 启动带认证的本机服务。不要公开命令或转发端口。关闭终端、切换到文件模式或忘记连接都不会停止服务。停用时先在「管理 CLI 命令」复制停止命令并在终端执行，再选择「忘记 CLI 连接」。

## 测试

使用 Node.js 24 或 26（需支持 `node:module` 的 `stripTypeScriptTypes`）。在 zsh 中运行离线测试：

```sh
unset QUOTA_LIVE
node --test tests/*.test.mjs
```

不要设置 `QUOTA_LIVE=0`：非空字符串也会启用真实 Codex CLI 测试。离线测试覆盖额度解析、授权、刷新和托盘等逻辑，不能替代 HarmonyOS 真机上的权限、窗口和卡片验证。

## 常见问题与限制

**登录后仍没有额度？** 文件模式需要 ChatGPT 登录生成的 `auth.json`，仅有 API Key 不适用。登录过期时重新运行 `codex login`，再点击「重新读取并刷新」。若账号没有返回订阅额度，请检查套餐和 Codex 访问权限。

**为什么只看到一个周期，或突然查询失败？** 周期和重置时间以服务端实际返回为准。文件模式依赖非公开的官方内部接口，接口或登录文件格式变化可能导致查询失败。遇到限流时请降低刷新频率，稍后重试。

## 许可

本项目采用 [MIT + NO CLAUDE（MITNC-1.0）](LICENSE)，**不是标准 MIT，也不是 OSI 批准的许可证**。第 2 节排除对 Anthropic 及条款所定义的其他排除方的授权，并限制向其转授或提供作品。再分发和衍生作品须保留相应声明并继续遵守该限制，具体以许可证原文为准。

带有 Huawei 版权及 Apache-2.0 声明的文件保留原声明，适用 [Apache License 2.0](LICENSES/Apache-2.0.txt)。
