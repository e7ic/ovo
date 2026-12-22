# OVO 多色图标 · v1

23 枚由内置 ImageGen 独立生成的透明 PNG。风格依据用户提供的 Explore 分类图标：圆润几何轮廓、两到三层色块、深色背景下的清楚识别。

最新面形更新：`gateway.png` 已替换为薄荷绿与深青色实心路由器，以设备、天线和指示灯表达本地网关，提示词见 [路由器版](prompts-gateway-router.md)。`docs.png` 保留青蓝色实心文档，提示词见 [文档面形更新](prompts-filled-update.md)。本轮其余 22 枚保持原样；旧提示词中的盾牌版本仅作历史记录。

## 图标清单

| 用途 | 文件 |
| --- | --- |
| 品牌和站点 | `ovo.png`、`studio.png`、`api.png`、`docs.png`、`globe.png` |
| 本机能力 | `gateway.png`、`lock.png`、`link.png`、`terminal.png` |
| 状态反馈 | `warning.png`、`success.png`、`info.png` |
| 操作 | `settings.png`、`favorite.png`、`search.png`、`copy.png`、`open.png`、`add.png`、`close.png`、`arrow-right.png`、`refresh.png`、`pause.png`、`play.png` |

所有 PNG 均从生成结果原样复制，保留透明通道，没有手绘、SVG 替代或后期抠图。使用 CSS 设定显示尺寸；返回箭头旋转复用 `arrow-right.png`。状态小圆点为 CSS 指示器。显示建议：操作图标 16–24 px，站点图标 32–40 px，较大说明图标 40–56 px。

生成提示词按组保存在 [产品图标](prompts-product.md)、[操作图标](prompts-actions.md)、[状态与品牌](prompts-status.md)。实际图像有轻微生成纹理；应以交付的 PNG 和实际尺寸预览为准，不将提示词中的平色约束视作矢量精度承诺。透明填色有瑕疵的版本已经舍弃，未收入本目录。

开发预览：`/icons.html` 可在深灰和 OVO 紫色背景上比较 16 / 24 / 32 / 56 px；原型通过 `src/icons.jsx` 统一引用。图标总览也作为单独入口进入构建产物。

用户的参考截图仅作为设计参考，不属于本图标资产包。
