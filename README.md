# EXIF Watermark

为 JPEG 照片添加签名与相机参数，支持原生 macOS 图形界面和原有 Python 命令行脚本。

## macOS 图形界面

运行环境为 macOS 13 或更高版本。应用使用 SwiftUI、AppKit 和 ImageIO，无需 Python 或第三方运行库。

在已安装 Xcode Command Line Tools 的 Mac 上构建：

```sh
bash scripts/build-macos.sh
open "dist/EXIF Watermark.app"
```

生成的 `.app` 可以复制到“应用程序”目录。构建默认使用当前 Mac 的 CPU 架构，采用本机临时签名；尚未进行 Developer ID 签名或公证。

1. 点击“添加照片”或拖入 JPG/JPEG 照片、文件夹，自动扫描子文件夹。
2. 在左侧点击照片缩略图，中间查看预览，右侧调整样式与参数。拖动左侧栏与预览区之间的分隔线可调整边栏宽度，缩略图随宽度等比例缩放，完整显示照片。缩略图在后台加载并缓存。
3. “签名叠加”支持自定义透明 PNG、签名尺寸、居中、四个独立边距和 EXIF 开关。尺寸以照片长边为基准，边距以宽度为基准；居中模式下签名位于参数上方。
4. “相机信息栏”根据 EXIF 自动选择 Sony / Hasselblad 模板，其他相机使用白色信息栏。
5. 选择输出文件夹并“导出全部”。可调整 JPEG 质量，处理中可以停止；停止会等待当前照片完成。失败项目可查看具体原因。

输出保持原照片分辨率（信息栏会增加高度），统一保存为 JPEG。预览最长边为 1600 像素，导出使用完整像素。应用处理 EXIF 方向，保留 EXIF（包括已有 GPS 数据），将创建和修改时间设为拍摄时间；有时区偏移时使用该偏移，无偏移时按本地时区解释，没有拍摄时间则保留正常导出时间。输出转换到 sRGB。

输出统一放入所选文件夹，命名为 `原名-sig.jpg`。同名文件自动编号为 `原名-sig-1.jpg` 等，不覆盖原件或已有结果。导入时会跳过这些输出命名，避免重复加水印。所有处理均在本机进行。

图形版使用原生图形引擎与仓库内的字体、签名和品牌模板；签名采用加亮混合，文字采用原生抗锯齿绘制，效果与 Python 脚本不保证逐像素相同。

快捷键：`⌘O` 添加照片，`⇧⌘E` 导出全部。

## 验证

```sh
bash scripts/test-macos.sh
```

测试覆盖 EXIF 方向、预览尺寸、相机参数、拍摄时间、同名输出保护、无 EXIF 照片、极小图片、递归扫描、无效签名与损坏照片。测试只在临时目录生成图片并自动清理。

## 原有 Python 脚本

原脚本继续独立使用。安装依赖后，从项目根目录运行（脚本通过相对路径读取部分资源）：

```sh
python3 -m pip install Pillow exifread blend-modes numpy
python3 exif-watermark-embed.py /path/to/photos --center --size 0.15
python3 exif-watermark-embed.py /path/to/photos --padding 0.02 --padding-exif-bottom 0.03
python3 exif-watermark-bar.py /path/to/photos
```

Python 脚本保留其原有行为；上述 GUI 的防覆盖、缺失 EXIF 兼容等保证仅适用于 macOS 应用。
