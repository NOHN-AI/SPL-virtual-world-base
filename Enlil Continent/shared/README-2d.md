# Second Reality · 2D 等距 demo

> ⚠️ 2026-12-05 状态：2D 客户端工程（`godot-2d/`，更早的 `demo2d/`）已整体删除且未入库，本文中的运行命令与工程路径全部失效。
> 本文件仅作为**设计参考**保留（造型口径、地形/着色器参数、位阶规则）。可复用代码在同目录 `terrain.gd` / `rank_mana.gd` / `creation.gd` / `profile.gd` / `ground.gdshader`。
> 当前方向：3D 大世界 + 赛璐璐渲染，与传奇人物立绘同画风。

卡通赛璐璐方向的 2D 斜 45° 版本，替代原 3D 写实版（3D 卡通写实已被否决，`godot-3d/` 目录已于 2026-12-05 删除；仿真桥保留在 `../bridge/bridge_server.py`，位阶/魔力池/奥能规则保留在 `rank_mana.gd`）。

> 风格迭代记录：第一版做成了 90 年代日式**厚涂**（观感接近 DNF），被否决；现版本为**日式动画赛璐璐**——干净线稿、两段式平涂阴影、明亮高饱和，全部 15 张资产已重制。

## 运行

```
demo2d\run2d.bat
```

或手动：

```
Godot_v4.7.2-stable_win64.exe --path <repo>\second-reality\demo2d
```

首次运行前若资源未导入，先执行一次 `--headless --path <proj> --import`。

## 操作

| 键 | 功能 |
|---|---|
| WASD | 世界平面移动（斜等距方向自动换算） |
| Shift | 奔跑 |
| 滚轮 | 相机缩放 0.55×–2.4× |

靠近 NPC 会出现名字标签。

## 开局建档

启动先进 `creation.tscn`，五屏：标题 → 性别 → 纪元 → 降生抽签 → 修炼路线，选完才进 `main.tscn`。

| 屏 | 内容 | 数据来源 |
|---|---|---|
| 性别 | 男 / 女，只换立绘、行走帧与称谓，不影响属性 | `player_portrait_male.png`、`player_portrait_female.png` |
| 发色 | 金（初始）/ 蓝 / 银，三选一，立绘与行走帧同步换色 | `player_portrait_*_{blue,silver}.png`、`player_{blue,silver}_walk_*.png` |
| 纪元 | 神代 → 阿尔法纪元共 7 个历史节点 | `demo/virtual_world.py` 的 `EraCalendar.ERAS` |
| 降生抽签 | 职阶（70 条 / 5 档权重池）+ 魔力亲和度（`100×u^2.2`）+ 魔力特性（觉醒率 2%） | `demo/vocations.py` 的 `VOCATION_POOL` / `AFFINITY_POOL` |
| 路线 | 法师（魔力池回复 +25%）/ 剑士（移速 +5%） | `demo/virtual_world.py` 的 `apply_route` |

数据不手抄：`data/creation.json` 由 `tools/export_creation_data.py` 从上面两个 Python 文件导出，改完源文件重跑即可。

> 资产命名：`hist_ayas_de.png` 是历史人物阿亚斯·DE（枢机主教）的立绘，**不是玩家立绘**，任何界面都不得拿它当玩家形象。
> 
> 玩家资产：立绘 `player_portrait_{male,female}.png`（金色基准）+ `_blue` / `_silver` 变体；行走帧 `player_walk_*` / `player_f_walk_*` 共 8 方向 × 4 帧 = 32 张/性别，蓝银变体由 `tools/recolor_hair.py` 离线生成，不重画。

```powershell
python tools/export_creation_data.py
```

抽签顺序与 `PlayerAgent.birth_draw` 完全一致（职阶 → 亲和度 → 特性），但**随机数实现不同**：Godot 是 PCG64，Python 是 Mersenne Twister。同一个 seed 在 Godot 内可复现，与 Python 侧同 seed 的结果不同。要两端同抽签，传结果而不是传 seed。

结果写进 autoload `Profile`（`profile.gd`），进游戏后由 `main.gd` 取用：左下角 HUD 的职阶与星数、立绘前缀、移速倍率。

调试：

```powershell
$env:SR2D_CREATE_STEP="draw"     # title|gender|era|draw|route
$env:SR2D_CREATE_SEED="424242"   # 固定抽签
$env:SR2D_CREATE_SHOT="<绝对路径>.png"
```

## 已实现

- **斜等距坐标系**：世界米制坐标 → 屏幕 2:1 投影（`iso_util.gd`，`TILE=64`）
- **程序化地面**：`ground.gdshader` 单张全屏 shader 画出草地、蜿蜒土路、水塘、中心石板广场。无瓦片、无接缝、随相机无限延伸
- **聚落**：6 栋木石房屋（含手绘描边）、5 组道具（水井/摊位/木桶）、8 个身份各异的 NPC、44 棵树
- **昼夜与时钟**：`CanvasModulate` 11 段关键帧调色；阿尔法历每年 360 天，现实 1 分钟 = 游戏 2 分钟，一昼夜 = 现实 12 小时。HUD 左上显示世界时钟。
- **视觉分层**：物件按脚点 y 深度排序（`y_sort_enabled`）、每件物体带椭圆接地阴影、全屏暗角
- **美术统一**：全部资产为日式动画赛璐璐风格（干净线稿 + 两段平涂阴影 + 高饱和），二次处理链为 去白边 → 裁透明边 → 缩放到显示尺寸 2× → Unsharp → 深色描边

## 未实现（下一步）

- **交互**：对话、交易、任务；目前 NPC 只有名字标签
- **战斗**：遇敌切战斗、战棋格子（若走混合玩法）
- ~~**女版行走帧**~~：已完成，`player_f_walk_*` 32 张（8 方向 × 4 帧）
- **远景**：世界边界目前是硬切，需要雾化或远景层

## 已知差距

当前是"可玩原型"级别，不是"最终幻想"级别。差距主要在：

1. 立绘是单帧静图，没有行走/待机动画，NPC 只能平移或静止
2. 地面靠程序化 shader，纹理丰富度不如手绘瓦片，放大看会发虚
3. 没有角色阴影投射到地面的实时计算，只有脚下一块椭圆
4. 场景元素数量有限，视野拉远后重复感明显

要把画质推上去，缺的是**手绘瓦片集 + 角色逐帧动画**，这两样靠 AI 单图生成解决不了，需要专门的资产管线（或买素材包）。

## 文件

```
demo2d/
├── project.godot
├── main.tscn            单 Node2D，挂 main.gd
├── main.gd              场景全代码构建：地面/聚落/道具/NPC/相机/HUD/时间
├── player.gd            玩家移动、步伐起伏、朝向翻转
├── iso_util.gd          等距坐标换算、阴影纹理生成
├── ground.gdshader      程序化地面
├── vignette.gdshader    全屏暗角
├── run2d.bat
└── assets/art/          15 张立绘与物件（均已描边处理）
```

## 光线

- 全局色调 `CanvasModulate` 按 11 段关键帧插值（深夜压到 `(0.30,0.36,0.58)`，避免"夜里像阴天下午"）。
- 角色不跟环境一起暗下去：`_char_light()` 先算目标色，再除以环境色得到 `modulate` 比值。因为 `modulate` 是乘法，除回去才能让角色像被单独照亮。白天抵消 72%，夜里 40%，黄昏往 `(1.0,0.90,0.74)` 推橙，夜里往 `(0.82,0.88,1.0)` 推冷。
- 树用同一套受光但乘 0.90，比角色暗一档。
- 夜间萤火：`GPUParticles2D` 挂在相机下，`local_coords=true` 跟随视角；`preprocess=9.0` 保证进场即有满场粒子（不设时首帧几乎是空的）。alpha 由环境亮度反推，白天自动隐去。

## 动画

- 主角待机呼吸：`scale.y ±0.6%`、`scale.x` 反向 0.7 倍，走路时叠 3.2px 上下弹跳，影子随步伐 `±3.5%` 缩放。
- 走路扬尘：脚下 `GPUParticles2D`，移动时 `emitting=true`，0.55s 寿命的暖灰小点。
- NPC：正弦呼吸位移 1.4px + `±0.010` 弧度轻微晃动，每个 NPC 有独立相位，不会整齐划一。
- 树：绕脚点 `±0.005~0.012` 弧度摆动，独立相位。

> 以上都是程序化动画，不是逐帧。走路时没有迈腿动作——单张立绘的固有限制。要真正的八方向行走，需要每角色 8 组 4 帧序列图。

## 截图

`SR2D_SHOT` 指定输出路径、`SR2D_HOUR` 指定时刻，无头跑一遍即可出图：

```powershell
$env:SR2D_SHOT="C:\...\shot.png"; $env:SR2D_HOUR="22.0"
& "C:\Users\q3265\AppData\Local\Godot\Godot_v4.7.2-stable_win64_console.exe" --path . --resolution 1280x720
```

连续帧（GIF 用）：

```powershell
$env:SR2D_GIF_DIR="C:\...\_frames"; $env:SR2D_GIF_N="20"; $env:SR2D_GIF_DT="0.5"
$env:SR2D_GIF_WALK="1"; $env:SR2D_AUTO_DIR="0,-1"   # 自动朝某方向走
```

## P0 已落地

| 项 | 实现 | 验证方式 |
| --- | --- | --- |
| 八向行走 | 8 套 × 4 帧，`Player2D.frames_by_dir` 按输入角度分 8 桶选表 | 8 个方向各跑 10 帧，`facing8.png` 对照 |
| NPC 闲逛 | `_update_npc()` 状态机 idle→walk，半径 2.2–4.6 米，撞人或撞物即停 | 20 帧 × 0.5 秒连拍，位置分散无重叠 |
| 碰撞 | 场景构建时收集圆形碰撞体到 `obstacles`，`Player2D._blocked()` + 单轴滑动 | 贴房行走不穿模 |
| 水面减速 | 圆内速度 ×0.55，脚步声切水声 | 进池塘明显变慢 |
| 音效 | `tools/make_sfx.py` 程序合成 3 种脚步 + 风声循环，脚步按 `sin(bob_t)` 过零触发 | 需人耳确认 |
| 新手引导 | 四段：移动 → 缩放 → 奔跑 → 交谈提示，达成条件才推进，末条 4 秒后淡出 | 走 3 米后提示自动切换 |

音效是合成的占位素材，不是成品。换正式音效时只需替换 `assets/sfx/*.wav`，代码不用动。

## P1 世界接活

`world_client.gd` 用 Godot 内置 `WebSocketPeer` 连 `ws://127.0.0.1:8766`，只读，不回写。

启动顺序：

```powershell
# 先起仿真桥（--warmup 是开服前快进的年数，越大社会越成熟）
python Enlil Continent/bridge/bridge_server.py --warmup 60 --agents 24
# 再起游戏
.\run2d.bat
```

连上之后：

- 本地摆拍的 8 个村民退场，改由仿真 agent 接管；断开则自动回落，画面不会空
- 仿真坐标 0–60 按 `SIM_SCALE=0.8` 铺成 48 米（`main.gd` 的 `sim_to_world`）
- 只渲染离玩家最近的 16 个，避免一屏挤成一团（`AGENT_SHOWN`）
- 快照是 2Hz，客户端按 `lerp` 补间成连续移动——**这是表演层，不代表仿真的真实步态**
- 职业决定立绘（`VOC_MAP`），职业为空则按 id 哈希挑，避免满屏同一个村民
- HP < 45 的 agent 立绘发灰
- 落点撞到建筑会沿径向推出（`_push_out`），否则会看到人站在屋顶上

时间：联机使用快照的 `wt` 显示日期与昼夜，离线按 2 倍流速推进本地时钟。开服预热后的居民状态对应初始日期。此后每到阿尔法历 1 月 1 日零点，桥接推进 1 次仿真 tick，并在同一帧快照发出新日期和居民状态。

引用的新脚本：

- `tools/slice_walk.py <源图> <输出目录> <前缀>` — 精灵表切分 + 上半身重心对齐 + 描边
- `tools/make_sfx.py <输出目录>` — 程序合成音效
- `tools/make_gif.py <帧目录> <gif> <对比条>` — 合成 GIF
