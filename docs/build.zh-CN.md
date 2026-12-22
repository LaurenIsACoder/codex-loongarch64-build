# 构建说明

## 适用范围

本文记录在原生 LoongArch64 Linux 主机上可复现构建 Codex CLI `0.179.0`
的方法，目标是完全静态的 `loongarch64-unknown-linux-musl`：

- Codex tag：`rust-v0.179.0`
- OpenAI 的 `rusty_v8` 152.2.0，提交 `90a65f887a0c0f048f3784afbcb320b373c8a2e0`
- `seccompiler` crate：`0.5.0`
- Codex Rust：`1.99.1`
- V8 原生 Rust 编译器：`nightly-2026-06-17`，配套 Chromium 精确锁定的 vendored
  标准库源码快照 `b998449636a48e2c4a362809085b600a0174e1f2-5`

## 与主机系统隔离

请把仓库放在空间充足的普通用户目录中。下载的软件包、解包后的编译器、
Rust、sysroot、本地原生库、源码和构建产物全部位于本仓库的 `toolchains/`、
`work/` 和 `artifacts/` 下。初始化过程只使用 `apt-get download` 下载 deb，
再用 `dpkg-deb -x` 解包；不会执行 `sudo`，不会安装系统包，也不会修改
`/usr`、`/opt`、系统 Rust 或系统动态加载器。

初始化阶段只依赖主机上常见的下载、归档工具，以及 `gcc`、`make`、
`python3`、`protoc`、`dpkg-deb`。随后使用的 Clang/LLD 21、GN、Ninja、Node.js、
ccache、pkgconf、musl、libcap、Rust 和 Cargo 都来自仓库内的私有目录。

## 构建流程

当前 AOSC 软件包固定为 LLVM 21.1.8-3、Node.js 26.14.0、Git 2.56.1、
CMake 4.5.1；Git、CMake、jsoncpp、rhash 也只在仓库内解包。系统软件索引
过旧时，可以通过 `APT_LISTS_DIR` 指定单独刷新的 APT 索引目录。
16 GiB 内存主机建议从 `CARGO_BUILD_JOBS=3` 开始，同时限制 Cargo 与
嵌套 V8/Ninja 的并行度。

0.179.0 使用的 SQLx、MCP Rust SDK、HTTP/3，以及 Cargo 解析工作区需要的
Windows MXC 依赖，均保留上游固定 revision 并切换为本地源码路径。

```bash
scripts/setup-local-toolchains.sh
scripts/fetch-sources.sh
scripts/apply-patches.sh
scripts/build-codex-loongarch64.sh
scripts/build-ripgrep-loongarch64.sh
scripts/package-release.sh
```

各阶段完成以下工作：

1. 在 `toolchains/` 中准备隔离的静态 musl 编译环境和 sysroot。
2. 获取固定版本的 Codex、`rusty_v8`、`seccompiler` 及 Cargo Git 依赖。
3. 应用 LoongArch64 landlock/seccomp 补丁；当 vendored protoc crate 没有
   LoongArch64 载荷时使用主机 `PROTOC`；再应用 `rusty_v8` 源码构建补丁，
   并把 Cargo 依赖切换到本地路径。
4. 先构建静态 bubblewrap，把其 SHA-256 写入 Codex，再在同一次 Cargo
   调用中构建 `codex`、`codex-exec-server` 和 `codex-code-mode-host`。三者均使用仅作用于
   目标架构的 `+crt-static`、`-static`、medium code model 和 LLD 参数。
5. 构建静态 ripgrep，生成裸二进制和标准 package 两类发布资产。

## Loongnix 25 构建说明

Loongnix 的 APT 索引缺少部分 AOSC 包。先核对 AOSC 索引中的校验和，
再把相应的 LoongArch64 软件包放进 `toolchains/downloads/debs/`。
脚本按包名复用缓存，每个包只保留一个版本。额外动态库见
[英文构建说明](build.md#loongnix-25-host-notes)。如需使用其他 Cargo 镜像，
请在运行 setup 前用 `CARGO_CONFIG_FILE` 指定缓存目录外的配置文件。

打包检查需要 Python 3.9 以上版本及 `grpcio`、`protobuf`。请保留对应的
Codex 源码，检查脚本会用 `protoc` 从其中的协议定义生成临时客户端，
通过本机回环地址连接 Code Mode，执行 JavaScript 并关闭会话。

## 为什么 `rusty_v8` 需要补丁

`rusty_v8` 没有发布 LoongArch64 预编译包。改为源码编译后还会遇到
Chromium 构建规则在 LoongArch64 上缺少可用 GN Clang toolchain 标签、
传入目标不支持的 Clang 参数、musl 目标选择不完整，以及假定存在 Chromium
预编译 Rust 工具链等问题。Chromium 生成的 GN 规则还精确引用了它所锁定的
vendored Rust 标准库文件，普通 `rust-src` 组件不能直接替代。初始化脚本会
校验 Chromium Linux 工具链归档的 SHA-256，只从中提取与架构无关的标准库
源码，再与仓库内原生 LoongArch64 Rust nightly-2026-06-17 编译器组合；归档中的 x86_64
程序不会被执行。`patches/rusty_v8/152.2.0/` 中的补丁只处理这些构建基础设施
缺口。

`codex` 主程序本身不直接链接 V8，但 `0.179.0` 的完整标准 package 还必须
包含 `codex-code-mode-host`，而这个伴随程序通过 Code Mode runtime 依赖
`rusty_v8`。因此，只编出 `codex` 可以通过普通 CLI 冒烟测试，却会在开启
Code Mode 时因缺少 host 而失败。发布构建必须把二者作为一组编译、打包和验证。

## 期望输出

- 未裁剪构建二进制：
  `work/build/target-codex-0.179.0/loongarch64-unknown-linux-musl/release/codex`
- 独立命令执行程序位于同目录下的 `codex-exec-server`
- 未裁剪 Code Mode host：同目录下的 `codex-code-mode-host`
- 静态 bubblewrap：同目录下的 `bwrap`
- 静态 ripgrep：`toolchains/ripgrep/bin/rg`
- 裁剪后的发布资产：`artifacts/v0.179.0/`

`scripts/package-release.sh` 会检查 `codex`、`codex-exec-server`、Code Mode host、ripgrep 和
bubblewrap 四个打包二进制；只要其中任何一个包含 ELF interpreter 或动态
`NEEDED` 依赖，打包就会中止。归档完成后还会在临时目录解包，核对标准布局，
并通过gRPC 握手、创建 session、执行 JavaScript 和关闭 session 来验证
Code Mode host，而不只检查文件是否存在。

## 可选覆盖项

可以通过环境变量覆盖主要版本和目录，例如 `TOOLCHAIN_ROOT`、`WORK_ROOT`、
`ARTIFACTS_ROOT`、`MUSL_SYSROOT`、`STABLE_TOOLCHAIN`、
`V8_RUST_TOOLCHAIN`、`V8_RUST_SYSROOT`、`NIGHTLY_SYSROOT` 和
`RIPGREP_VERSION`。默认值就是本文记录的仓库内固定配置。
