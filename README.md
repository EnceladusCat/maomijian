# 毛咪剪

毛咪剪是一款面向录屏剪辑的 macOS 视频编辑器，使用 Swift、SwiftUI 和 AVFoundation。

可通过「毛咪剪 → 语言」在简体中文和 English 之间切换。

MaoMiJian is a macOS video editor for screen recordings. Choose **毛咪剪 → 语言 → English** to switch the interface.

- 在多轨时间线上剪切音视频和图片，可查看音频波形、拖框多选、批量切割、调倍速和音高。多选后可在属性栏统一设置时长，并让原本相邻的片段保持相接。
- 支持拖入 WebM 视频或纯音频。毛咪剪会在本机创建供工程使用的兼容副本。
- 添加文字、箭头、形状、计时器、高亮和局部放大。文字和形状有 3D 样式，高亮可淡入淡出，局部放大可调整边框。
- 将转场拖到素材首尾或接缝，拖动门形标记的边缘调整时长。预览可选择 1080p、720p、540p 或 360p。
- 在同一个视频或图片上堆叠滤镜，单独调整强度和顺序。「去除背景」会从素材边缘自动采样颜色，可调敏感度去除绿幕、蓝幕等单色背景。
- Apple 芯片版内置 RealPLKSR。素材库右键可离线高清化并生成保留透明度的新 PNG，时间线上右键可直接替换片段。小图最高放大 4 倍。
- 导入 SRT、统一设置字幕样式并保存常用模板。可单独导出 M4A 音频、SRT 字幕，也可一次导出两个文件。
- macOS 26 上可在本机生成自动字幕并查看预计剩余时间。支持批量校对、本机字幕翻译和双语字幕。已有口播稿时，可用「按稿校对」预览改动并保留字幕时间码。编辑时自动保存恢复草稿。
- 「字幕 → 配音」可用 Audio8-TTS 0.1B ONNX INT8 在 Apple 芯片 Mac 上朗读原文或译文，并按字幕时间放入音频轨。「即转」可先试听输入文字生成的配音，再导出为 M4A 或 WAV。
- MP4 默认用 HEVC（H.265）均衡档导出，均衡和高质量档的默认视频码率分别为 2 Mbps 和 6 Mbps。Apple 芯片 Mac 可选「录屏压缩」。同时支持 H.264、文件大小估算和高码率近无损选项。
- 「导出当前帧」可按画布比例以最高 4K 保存播放头处的 PNG，包含字幕和特效。

## 下载

预编译版适用于 Apple 芯片 Mac 和 macOS 14 及以上。下载 ZIP，解压后将「毛咪剪.app」移入「应用程序」。发布包采用临时签名，未做 Apple 公证，macOS 可能提示无法验证开发者。也可以在本机按下文从源码构建。

[GitHub Releases](https://github.com/EnceladusCat/maomijian/releases)

轻量版首次使用图片高清化或人声分离时会自动下载对应模型，后续可离线运行。完整包已内置这两组模型。

旧版 .framecut 工程可以用毛咪剪打开。仓库的「示例」目录提供了一个可直接打开的工程及其演示素材。工程仍需访问其引用的音视频文件。

[使用说明](使用说明.md) · [示例工程](示例)

## 从源码构建

安装 Xcode 或 Xcode Command Line Tools、Python 3 和 `pkg-config`，使用 macOS 14 或更新的 SDK。在仓库根目录运行：

```sh
./build.sh "$PWD/毛咪剪.app"
open "毛咪剪.app"
```

构建脚本使用当前 Mac 的架构。Apple 芯片版构建时会联网打包 Python、ONNX Runtime、Audio8 推理组件和 RealPLKSR 权重。运行像素与时间线检查的命令见[使用说明](使用说明.md#从源码构建)。

Apple 芯片版可运行 `bash Scripts/package-compact.sh "$PWD/毛咪剪.app" "$PWD/dist"` 生成轻量版 ZIP 和对应的 FFmpeg 源码 ZIP。发布轻量版时同时提供源码 ZIP。

## 许可证

本项目代码与自有资源以 [MIT 许可证](LICENSE) 发布。WebM 导入和 M4A 配音导出使用 [FFmpeg](https://ffmpeg.org/)（LGPL 2.1 或更高版本），其中 AV1 解码使用 [dav1d](https://www.videolan.org/projects/dav1d.html)（BSD-2-Clause）。构建包附有对应源码、构建脚本和许可。随包附有第三方运行组件的许可与声明。Audio8 的预优化解码图和首次使用时单独下载的模型权重适用 [Audio8 Community License v1.0](Resources/Audio8/decoder-graph-LICENSE.txt)。
