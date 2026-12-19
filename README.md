# EnvShield

[![KernelSU](https://img.shields.io/badge/KernelSU-ARM64-2563EB?style=flat&labelColor=1F2937&logo=linux&logoColor=white)](https://kernelsu.org/) ![Android](https://img.shields.io/badge/Android-11%2B%20%C2%B7%2016KB-16A34A?style=flat&labelColor=1F2937&logo=android&logoColor=white) ![WebUI](https://img.shields.io/badge/WebUI-Material%203-0284C7?style=flat&labelColor=1F2937&logo=google&logoColor=white) [![License](https://img.shields.io/badge/License-MIT-475569?style=flat&labelColor=1F2937&logo=opensourceinitiative&logoColor=white)](LICENSE)

面向 **KernelSU** 的一键常用组件套件，整合 Zygisk 运行时、Vector (LSPosed) 框架、环境隐藏、Play Integrity、密钥证明、应用列表隐藏与系统属性修正等主流组件，刷入即用，提供原生 WebUI 与 `envctl` 命令行管理。

## 运行要求

- **Root 框架**：KernelSU（不兼容 Magisk / APatch）
- **架构与系统**：ARM64，Android 11 及以上（API ≥ 30），全部 64 位二进制均已按 16KB 页大小对齐
- **安装与冲突避让**：纯 64 位设备自动移除 32 位冗余库；检测到已安装的同类型主流模块（如 Tricky Store、LSPosed、PlayIntegrityFix、HMA-OSS、SUSFS、Shamiko 等）时保留外部模块并自动关闭对应内置组件，同时写入安装输出与运行日志（若存在其他独立 Zygisk 运行时，则自动停用外部模块由内置 ReZygisk 接管，保留原文件）

## 集成组件

| 组件 | 版本 | 职责 | 协议 |
| :--- | :--- | :--- | :--- |
| [ReZygisk](https://github.com/PerformanC/ReZygisk) | `d856648` | Zygisk 运行时（支持 Android 11–18，单目录插件加载） | [AGPL-3.0](THIRD_PARTY_LICENSES/AGPL-3.0.txt) |
| [susfs4ksu-module](https://github.com/sidex15/susfs4ksu-module) | `v1.5.2+_R28` | SUSFS 内核态路径与挂载隐藏（兼容 v1.5.x / v2.0+） | [AGPL-3.0](THIRD_PARTY_LICENSES/AGPL-3.0.txt) |
| [NoHello](https://github.com/MhmRdd/NoHello) | `v0.0.7` | 标准内核进程级挂载隔离与 `umount` 热重载 | [MIT](THIRD_PARTY_LICENSES/MIT-NoHello.txt) |
| [TEESimulator](https://github.com/JingMatrix/TEESimulator) | `v4.0` | `keystore2` 密钥证明守护进程（独立于 Zygisk） | [GPL-3.0](THIRD_PARTY_LICENSES/GPL-3.0.txt) |
| [PlayIntegrityFork](https://github.com/osm0sis/PlayIntegrityFork) | `v19` | Play Integrity 设备指纹适配（内嵌 [ShadowHook](THIRD_PARTY_LICENSES/MIT-shadowhook.txt)） | [GPL-3.0](THIRD_PARTY_LICENSES/GPL-3.0.txt) |
| [HMA-OSS](https://github.com/frknkrc44/HMA-OSS) | `oss-179` | 基于 `system_server` 的应用列表隔离 | [AGPL-3.0](THIRD_PARTY_LICENSES/AGPL-3.0.txt) |
| [Vector](https://github.com/JingMatrix/Vector) | `v2.2` | Zygisk 模块框架与管理器（可独立停用） | [GPL-3.0](THIRD_PARTY_LICENSES/GPL-3.0.txt) |
| 属性修正脚本 | 内置 | `scripts/props.sh` 三阶段差量属性修正与 `VerifiedBootHash` 支持 | [MIT](LICENSE) |

## 安装与使用

1. 从 Releases 下载模块包，或本地运行 `sh ./build.sh` 生成 `dist/EnvShield_<version>.zip`。
2. 在 **KernelSU 管理器 → 模块 → 安装** 刷入并重启设备。
3. 在模块列表中点击 **EnvShield → 打开** 进入 WebUI。

### WebUI 结构

- **概览**：运行状态、异常提示、常用快捷操作、ADB 三态手动切换与可折叠的运行环境详情。
- **防护**：运行模式选择（完整 / 无框架 / 仅底层）、底层防护与核心功能独立开关；点击功能项左侧打开对应配置弹窗。
- **高级**：属性增强与 `VerifiedBootHash`、SUSFS 内核参数、SUSFS / NoHello 仲裁策略、7 份规则文件在线编辑与导入。

### 命令行（`envctl`）

```sh
ENVCTL=/data/adb/modules/envshield/bin/envctl

su -c "$ENVCTL status"                    # 查看运行状态
su -c "$ENVCTL preset <full|stealth|minimal|reset>"
su -c "$ENVCTL adb <off|usb|wifi>"        # 手动切换 ADB 调试
su -c "$ENVCTL open-vector"               # 打开 Vector 管理器
su -c "$ENVCTL open-hma"                  # 打开 HMA-OSS 管理应用
su -c "$ENVCTL hma-sync [--force]"        # 统一同步 HMA / 内核 UID 位图 / 证明范围
su -c "$ENVCTL lkm-patch <status|apply|restore|toggle>" # 按需修补或还原官方 LKM
su -c "$ENVCTL pif-fetch [-s] [-m]"       # 更新 Play Integrity 指纹
su -c "$ENVCTL teesim-apps <add|remove> <pkg>"
su -c "$ENVCTL boot-hash <64位SHA256|clear>"
su -c "$ENVCTL restart-daemons"           # 热重载后台守护进程
su -c "$ENVCTL disable-conflicts"         # 自动避让同类型冲突模块
su -c "$ENVCTL logs [行数] [标签]"         # 查看运行日志
```

## 机制说明

- **SUSFS / NoHello 自动仲裁**：启动时自动检测内核是否集成 SUSFS；存在 SUSFS 时启用内核态隐藏并自动让位 NoHello，标准内核下跳过 SUSFS 并由 NoHello 接管挂载隔离。
- **默认自动维护**：开机自动按本机**已安装黑名单应用**同步 HMA-OSS 规则与内核 UID 隐藏位图（检测到手动修改 HMA 后自动让位）；首次开机联网拉取 Play Integrity 指纹；系统 ADB 设置默认保持原样，不自动修改。
- **进程 UID 隐藏（LKM 按需增强）**：刷入模块时不修改启动分区，仅按本机 KMI 保留匹配补丁镜像；官方 KernelSU 3.x LKM 用户可在 WebUI「高级 → 进程 UID 隐藏」中手动修补启用或随时还原官方版本（补丁位于 `patches/kernelsu-uid-hide.patch`，通过 `.github/workflows/build.yml` 自动构建全 KMI 镜像）。
- **非作用域应用纯净编译（Vector dex2oat 守卫）**：自编译 `dex2oat64`/`dex2oat32` 包装器自动同步 Vector 已启用模块的作用域，仅对系统框架与作用域内应用禁用 ART 内联；其余第三方应用直接透传系统原厂 `dex2oat` 编译，开机及「同步规则」时自动重置已残留 `inline-max-code-units=` 标记的非作用域 ODEX，避免跨 Android 版本暴露编译特征。
- **硬件证明与卸载保留**：本模块不内置任何 `keybox.xml`。如需使用硬件证明，请自备有效证书放至 `/data/adb/teesim/keybox.xml` 并执行重载服务。卸载模块时清理运行时数据并保留用户自备的 `keybox.xml`。
- **最小 SELinux 策略**：根据已启用组件和内核环境动态裁剪 `sepolicy.rule`，停用 Vector 或 Zygisk 时不保留多余策略规则。

## 构建与校验

```sh
sh ./scripts/verify.sh   # 语法、合规、16KB ELF 对齐、CSS 与单元测试
sh ./build.sh            # 生成 dist/EnvShield_<version>.zip 及 .sha256
```

版本号统一在 [module/module.prop](module/module.prop) 的 `version=` 维护，运行 `sh ./build.sh` 时会自动同步 `versionCode` 与打包文件名，WebUI 与 CLI 均在运行时读取该值。

自编译组件的源码补丁位于 `patches/`，构建脚本见 `scripts/build-nohello.sh`、`scripts/build-pifork.sh`、`scripts/build-uidctl.sh` 与 `scripts/build-dex2oat.sh`。

## 许可协议

EnvShield 原创脚本、WebUI、CLI、构建脚本与补丁采用 [MIT License](LICENSE)。集成的第三方开源组件仍受各自上游协议约束，完整归属与协议文本见 [NOTICE](NOTICE) 与 [THIRD_PARTY_LICENSES/](THIRD_PARTY_LICENSES)。
