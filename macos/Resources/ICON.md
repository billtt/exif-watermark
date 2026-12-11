# EXIF Watermark 应用图标

平面风格：深蓝圆角底板、米白色几何光圈、一笔青色署名曲线。简化细节，无立体高光或投影，强调小尺寸辨识度。

- 原始资源：`AppIcon.png`，保留透明背景。
- 生成方式：内置 image_gen 工具（imagegen 技能），非 CLI。
- 构建：`bash scripts/build-icon.sh` 用系统 `sips` 生成 16–1024 像素各档图像，再用 `iconutil` 打包为 `.build/AppIcon.icns`。
- `build-macos.sh` 自动将图标加入应用，`Info.plist` 通过 `CFBundleIconFile` 引用。

## 最终生成提示词

```text
Use case: logo-brand.
Create a SINGLE minimal FLAT macOS app icon for a photo watermark tool.
1024x1024 square canvas, transparent outside the icon. A centered solid very dark navy rounded square, occupying 88% of the canvas. Inside, one bold ivory geometric camera aperture symbol constructed from six simple flat solid shapes around a hexagonal negative-space opening. A single short smooth turquoise signature-like swoosh crosses the aperture at the lower right; keep it extremely simple, one consistent-weight line with rounded ends, no loops, no lettering. Spacious, balanced composition, optical centering, strong silhouette legible at 16px. Maximum THREE absolutely solid colors: dark navy, ivory, turquoise. Flat vector-logo appearance with crisp clean edges and zero texture.
STRICT: no gradients, no lighting, no highlights, no shadows, no bevels, no gloss, no reflections, no metallic material, no glass, no 3D, no outlines around the tile, no ornamental detail, no text, no characters, no labels, no mockup, no perspective. This is a deliberately spare flat symbol, like a professionally drawn minimal vector app icon. Outside the rounded square must be true alpha transparency.
```
