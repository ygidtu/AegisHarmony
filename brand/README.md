# Aegis — 品牌标志交付

> 生成流程：`brand-visual-brief` → `visual-motif-derivation` → `mark-to-spec`（photo-abstract-editorial 的编辑版用等值矢量合成替代 AI 生图，理由见下）。
> 源配置：`mark.json`。**所有产物都由它派生，不要手改 SVG/PNG**。

## 1. 一句话说明

新标志是**一圈即将走完、还差最后一格的时间**：304° 的环，右下留 56° 的断口。
旧标志是「渐变底 + 白盾 + 对勾」——安全类最拥挤的符号组合，且与「每 30 秒跳一次」的产品事实毫无关系。

## 2. 交付清单

| 文件 | 用途 |
|------|------|
| `dist/mark.svg` | 全彩主版（矢量，默认浅底使用） |
| `dist/mark-mono.svg` | 单色版：烫印、雕刻、单色印刷 |
| `dist/mark-reverse.svg` | 反白版：深底、深色主题 |
| `dist/safe-zone.svg` | 安全区图（净空 = 1.14× 线宽） |
| `dist/scale-test.png` | 16/24/32/48/64 px 单色可辨性测试 |
| `dist/application-preview.png` | 六场景应用板 |
| `dist/spec.md` / `dist/spec.html` | 品牌规范（HEX/RGB/CMYK/HSL、对比度、变体、误用） |
| `dist/app-icon-1024.png` | **主应用图标**：`#146C94` 底 + 象牙环 |
| `dist/app-icon-512.png` | 同版 512 |
| `dist/app-icon-1024-dark.png` | 备选：墨黑底 `#0E1F2B` + 象牙环 |
| `dist/app-icon-1024-light.png` | 备选：界面底色 `#F4F6F8` + 蓝环 |
| `dist/app-icon-1024-swap.png` | **配色互换 A**：象牙底 `#F3F0E8` + 蓝环 `#146C94`（严格互换） |
| `dist/app-icon-1024-swap-edge.png` | 互换 A+：同上 + `#DED5C3` 极细同族描边（补圆角边界） |
| `dist/app-icon-1024-swap-sand.png` | 互换 B：暖砂底 `#E5DCC8` + 蓝环（圆角边界成立，**推荐**） |
| `dist/compare-swap-4up.png` | 互换四版并排（A / A+ / B / 原版） |
| `dist/compare-swap-3up.png` | 互换三版 + 浅/深壁纸场景 |
| `dist/scale-test-swap.png` | 互换版 16/24/32 px 最近邻放大检查 |
| `dist/editorial-1024x1536.png` | 编辑版品牌图（上半旧图标 / 下半象牙面板 + 母题 + 署名） |
| `dist/compare-before-after.png` | 新旧对比 + 小尺寸对照，用于评审 |
| `brand-brief.md` | Phase 1 简报（7 要素、场景底线、色彩约束） |
| `motif-derivation.md` | Phase 2-3 推导（空间事实评分、语义映射、v1–v5 迭代记录） |
| `make_assets.py` | 图标与编辑版的合成脚本（几何从 `mark.json` 读取，与矢量严格同源） |

## 3. 色彩规范

| 角色 | HEX | 用途 | 对比度 |
|------|-----|------|--------|
| primary | `#146C94` | 标志本体；应用图标底色 | 5.83:1 vs 白 |
| structural | `#0E1F2B` | 单色版；编辑版署名文字 | 16.81:1 vs 白 |
| panel | `#F3F0E8` | 图标前景（象牙环）；编辑版面板 | — |
| accent | `#48D2BE` | **未启用**（见下） | 1.64:1 vs panel（不足） |

**两项必须记录的覆盖与取舍：**

1. **色彩覆盖**：`photo-abstract-editorial` 要求色彩只从参考视觉提取。本项目的参考视觉是**待替换的旧图标**，其配色正是被否定的对象，因此按用户在 Phase 1 的授权，改为**锚定应用主色 `#146C94`**。这是显式覆盖，不是疏漏。
2. **accent 未启用**：`#48D2BE` 是深色主题的 UI 强调色，在象牙底上对比度仅 1.64:1，达不到标志所需的可辨性；若放进标志会造成「浅底看不见、深底才成立」。故保留在色板中但**不进入标志**（规范允许 accent 数量为 0）。

## 4. 应用底线

| 场景 | 规则 |
|------|------|
| 启动器图标 | ≥ 16 px 可用；系统裁切后仍留有 ≥ 11% 净空 |
| 单色 / 烫印 | 用 `mark-mono.svg`；最小线宽 1.76 px @16px，烫印建议 ≥ 12 mm |
| 深色底 | 用 `mark-reverse.svg` 或 `app-icon-1024-dark.png` |
| 安全区 | 四边净空 ≥ 线宽（11 单位 / 100 画布） |
| 禁止 | 拉伸变形、加渐变、加投影、把缺口改成闭合圆、在断口处加箭头或圆点 |

**大尺寸建议**：线宽 11 是为 16 px 服务的，在 ≥ 512 px 的户外或大屏场景会显得厚重。若需大面积使用，建议另出「细线副版」（线宽降至 7，其余参数不变），在 `mark.json` 里复制一份改 `width` 后重跑 `mark_spec.py` 即可。

## 5. 已知取舍（诚实记录）

- **loading 联想**：「开口环」在工具类图标里是通用语汇，容易被读成加载中。本方案用三点对冲：缺口在 5 点钟而非顶部、弧长 304° 近乎闭合、平头切口无箭头。若仍不满意，备选路线是「六点阵」（六位验证码）或「字母 A 几何切割」，两者都能进一步远离 loading 语义，代价是 16 px 表现下降。
- **编辑版为何不用 AI 生图**：`photo-abstract-editorial` 的标准产物是 1024×1536 的生成图。本项目的下方面板必须**可反推为图元**，而生成模型倾向于补细节（F7/F8）。故改用等值矢量合成：上半严格保留旧图标，下半用与 `mark.json` 同源的几何绘制，结果可控且与最终标志逐像素一致。
- **品牌合规**：`Aegis` 为上游 GPLv3 项目名，`bundleName` 亦为 `org.beemdevelopment.aegis.hm`。标志为原创，但正式分发前需做商标与品牌合规确认。

## 6. 替换到工程里（需先确认）

当前 `AppScope/resources/base/media/app_icon.png`、`entry/src/main/resources/base/media/app_icon.png`、`startIcon.png` 仍为旧图标。替换命令：

```bash
cp brand/dist/app-icon-512.png AppScope/resources/base/media/app_icon.png
cp brand/dist/app-icon-512.png entry/src/main/resources/base/media/app_icon.png
cp brand/dist/app-icon-512.png entry/src/main/resources/base/media/startIcon.png
```

替换后需重新 `assembleHap` 并增量安装（`hdc install -r`，**不要** `uninstall`）。

## 7. 配色互换版（浅底深环）

把主版的底色与环色对调：底色 `#F3F0E8`、环 `#146C94`。三个变体只差底色，几何完全一致。

| 版本 | 底色 | vs 纯白 | 环 vs 底 | 判断 |
|------|------|---------|---------|------|
| A 严格互换 | `#F3F0E8` | **1.14:1** | 5.12:1 | 大尺寸圆角轮廓在纯白/浅壁纸上几乎消失，图标读作"漂浮的环" |
| A+ 加描边 | `#F3F0E8` + `#DED5C3` 1px | 描边 vs 白 1.46:1 | 5.12:1 | 边界出现，但 1px 描边缩到 48–96 px 后仅 0.05–0.1 px，实际不可见 |
| B 暖砂 | `#E5DCC8` | **1.36:1** | 4.28:1 | 圆角成立、蓝环仍醒目，浅底关系保住，**推荐** |
| C 原版对照 | `#146C94` | — | 5.12:1 | 白底/浅壁纸上最"重"、最稳 |

**一个反直觉的实测结论（16 px）：互换版反而更清楚。** 浅色前景压在深底上会发生视觉膨胀，把 56° 的缺口吃掉——原版在 16 px 下环读成一个完整亮圈；互换后深色前景不膨胀，缺口能保住（见 `scale-test-swap.png`）。

**因此取舍是**：互换版赢在小尺寸可辨与轻盈气质，输在浅色环境下的边界感。若图标主要出现在桌面浅壁纸或应用商店白底列表，用 **B**；若只在深色主题环境呈现，A 可以接受。

