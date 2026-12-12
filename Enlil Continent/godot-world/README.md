# 恩利尔大陆 · 3D 世界客户端（P1 骨架）

方向：3D 大世界 + 赛璐璐渲染，画风对齐 `../art/` 里的传奇人物立绘。
P1 只做骨架：角色 + 第三人称相机 + 只读桥接 + HUD。地形、建筑、渲染风格在 P2–P4。

## 运行

先起桥接（另开一个终端）：

```
python Enlil Continent/bridge/bridge_server.py --port 8766
```

再起客户端：

```
C:\Users\q3265\AppData\Local\Godot\Godot_v4.7.2-stable_win64_console.exe --path Enlil Continent/godot-world
```

操作：WASD 移动（相对相机朝向）、空格跳、Q/E 或按住鼠标右键转视角。

## 验收用命令行参数（写在 `--` 之后）

| 参数 | 作用 |
|---|---|
| `--shot=<png>` | 到点截图后退出 |
| `--shot-frames=<N>` | 按帧数触发（默认 90；写 0 表示只按秒） |
| `--shot-seconds=<S>` | 按墙钟秒数触发（帧率不受控时用这个） |
| `--selftest` | 第 20 帧起按住 W，截图前打印位移与相机位置 |
| `--npcs=<N>` | 最多实例化 N 个 NPC 模型（0=不限），做性能二分用 |
| `--perf` | 每 2 秒打印 fps / draw call / 图元数 / CPU 帧耗时（给了 `--shot` 就默认开） |

跑测试建议再加引擎自带的保险 `--quit-after 900`：`main.gd` 解析失败时场景不会加载，
`--shot` 永远不触发，进程会静默挂住（实测踩过一次 240 秒）。

环境变量 `SR_WORLD_WS` 覆盖桥接地址（默认 `ws://127.0.0.1:8766`）。

## 结构

```
project.godot          Forward+ / Vulkan，主场景 res://scene/main.tscn
scene/main.tscn        只挂 main.gd，场景全部由代码装配
scripts/main.gd        环境 / 地面 / 玩家 / HUD / 快照分发 / 截图
scripts/player.gd      CharacterBody3D + SpringArm3D 相机
scripts/world_client.gd 只读 WebSocket 客户端（自管状态机，失败 5 次降级本地假数据）
shared/rank_mana.gd    位阶 / 魔力池 / 奥能规则
```

## 与 `../shared/` 的关系（重要）

`shared/rank_mana.gd` 是 `../shared/rank_mana.gd` 的**拷贝**——Godot 的 `res://` 不能引用工程根之外的文件。
**权威源是 `Enlil Continent/shared/rank_mana.gd`**，两边口径必须一致（它又与 Python 侧 `demo/virtual_world.py` 一致）。
改规则时改 `../shared/`，再同步拷过来；P3 引入 `terrain.gd` 时同理，届时会补一个同步脚本。

## A 阶段：角色模型（占位级）

`assets/chars/` 里的 4 个 glb 不是手工建模，是 `tools/make_game_ready.py` 从
`../models-3d/20261127-*-rig-model/base_basic_shaded.glb`（Hyper3D 出的 50 万面白模）减面而来：

```
blender.exe -b -P tools/make_game_ready.py -- <源glb> <输出glb> <目标三角数>
# lod0 = 24000（玩家）  lod1 = 12000（NPC）
```

实测（2026-12-05，780M 核显，1280×720，Forward+）：

| 项 | 值 |
|---|---|
| 24 个 NPC 同屏 | FPS 60，draw call 80–97，图元 18–41 万，CPU 帧 17.5 ms |
| NPC 面数合计 | 287,986 三角（每人约 12k） |
| 蒙皮 | 52 骨保留，4 段动作（idle/walk/run/happy，源名 human_000090/069/049/025） |
| 脚底对齐 | 网格 AABB 底边 -0.9468，`character.gd` 按 `get_aabb()` 抬到地面 |

已知不足，别当成成品：

- **画风不是立绘那种精致二次元**。白模是"半写实烘焙"，`shaded` 档把光照烤进贴图，
  换赛璐璐着色器也救不回脸和发丝；真正的对齐要走 B 路线（多视图重生成 + 手绘贴图）。
- 差异化只有：男/女两具 × 4 档极轻调色 × 随机朝向。`albedo_mix` 是整张贴图一起乘，
  皮肤也会跟着变，所以幅度压得很小；换装换发要等模块化体型。
- NPC 只播 idle：仿真里他们的位置是**年级**变化的，让他们走动是假动作。
- 源 glb 与 `models-3d/` 都在 `.gitignore` 里，产物不入库，删了只能重跑上面的命令。

### A2 阶段：职业专属 NPC（图生 3D + 立绘烘贴）

`assets/chars/` 里另有 4 个**职业专属**模型，是图生 3D（混元 shape 通道）产出后
用 Blender 管线补 UV、补贴图、减面到 12k 得到的：

| 模型 | 角色 | 源图 | 面数 |
|---|---|---|---|
| `npc_smith.glb` | 铁匠（战士组） | `assets-src/turnaround/smith_front.png` | 12,000 |
| `npc_merchant.glb` | 商人 | `assets-src/turnaround/merchant_front.png` | 12,000 |
| `npc_farmer.glb` | 农妇（法师组复用） | `assets-src/turnaround/farmer_front.png` | 12,000 |
| `npc_boy.glb` | 少年（贵族组复用） | `assets-src/turnaround/boy_front.png` | 12,000 |

**和 A 阶段（Hyper3D 减面）的本质区别**：

| | A 阶段 `npc_male_lod1` | A2 阶段这 4 个 |
|---|---|---|
| 骨骼 / 动画 | 52 骨 + 4 段动作 | **无**（shape 通道只给水密网格） |
| 贴图 | Hyper3D 的 shaded 档 | 立绘正面烘上去（**只有正面**） |
| 面数 | 12,000 | 12,000（同样） |
| 用途 | 通用 NPC（哈希分配性别） | 有职业辨识度的 NPC |

**已知不足**：

- **没有动画**。这 4 个是静态立牌。NPC 本来也只播 idle，所以观感损失有限；
  但若将来要让 NPC 走动，必须换回带骨骼的通道（rig 通道）或单独绑骨。
- **只有正面贴图**。柱面投影把整张立绘铺在模型正面 ±90°，侧面与背面取边缘像素 ——
  侧背面的颜色是**拉伸近似**，近景特写会露馅。真正的解法是多视图重投影（B 路线）。
- **农妇/少年是"借用"**：农妇穿围裙菜篮不像法师、少年也不像贵族，
  只是按 `main.gd` 的 `VOCATION_GROUP` 分配表在缺模型时暂时顶位。

**怎么接进游戏**：仿真侧 `demo/virtual_world.py` 的 `VOCATION_SKIN` 已经把职阶分成
sword/knight/mage/warrior/merchant/noble 六组，bridge 的快照带 `v`（职阶）字段；
`main.gd` 的 `VOCATION_GROUP` 把职阶映射到这 4 个模型（其余职阶仍走通用男女 LOD）。
两侧口径要一致时**两边一起改**。

**管线可重跑**（`models-3d/` 在 `.gitignore` 里，产物不入库）：

```
# 1. 裁立绘（去掉灰底留人物有效区，柱面投影才对得齐）
python models-3d/tools/crop_figure.py models-3d/cropped \
    "Enlil Continent/assets-src/turnaround/"*_front.png

# 2. Blender：weld -> 减面 -> 柱面 UV -> 贴图 -> 导出
tools/blender/blender-4.5.17-windows-x64/blender.exe -b \
    -P "Enlil Continent/models-3d/tools/bake_npc.py" -- \
    "Enlil Continent/models-3d/game_ready" \
    "Enlil Continent/assets-src/turnaround" 12000

# 3. 拷进 Godot 工程
cp "Enlil Continent/models-3d/game_ready/"npc_*.glb \
   "Enlil Continent/godot-world/assets/chars/"
```

**踩过的坑（别重复）**：

1. `tools/make_game_ready.py` **不能用** —— 它会删掉所有无材质网格（第 50-59 行
   `no_mat` 判定），而 shape 通道产物天生无材质，跑它等于全被丢掉。
2. Blender 4.x 的 `uv_layer.data` 是**按 loop（角）索引**，不是按顶点。按顶点写
   会让 UV 全落在错误的角上，贴图碎成三角噪点。
3. glTF 导出时会把 Blender 的 Z 向上转成 Y 向上。高度归一化与 UV 必须在
   Blender 的 Z 轴上算，且导出前要把正面转到与现有 NPC 一致（绕 Z 转 180°），
   否则包围盒变成 y=±4、衣服颜色糊到脸上。
4. **写 UV 前必须删掉导入文件自带的旧 UV 层**（`bake_npc.py` 里先
   `remove()` 全部再建新的）。沿用旧层时，weld/decimate 已把它的数据重新插值过，
   再写进去会与顶点顺序错位 —— 导出后表现为「u 退化成 x 的线性函数」
   （实测相关系数 -0.99）。
5. **u 用宽度轴 x 做参数化，不要用 atan2 角度**。立绘是正面平视图，横轴就是人物
   左右；角度参数化一旦猜错"前后轴"（Blender 里取决于导入约定），atan2 就退化，
   u 全被钳到 0/1 两端（实测：u 只有 `[0,0.1)` 与 `[0.9,1.0)` 两段，中间全空）。
6. **v 不要额外取反**。探针实测（`models-3d/tools/probe_uv_export.py`）：
   Blender 的 UV 是 V 向上，导出器会翻转成 glTF 的 V 向下。所以按 Blender 语义写
   （脚=v0、头=v1）即可，导出后自动符合 glTF 约定；多取反一次就上下颠倒。
7. **材质要走 emissive 通道**，与现有 NPC 一致（`baseColorFactor=[0,0,0]` +
   `emissiveTexture`）。走标准 `baseColorTexture` 会被场景光乘暗并被 toon 分带，
   与同场景里的现有 NPC 亮度对不上。
8. **不要用 Mapping 节点做 UV 变换**。Blender 导出时会转成
   `KHR_texture_transform` 扩展，而 **Godot 4.7 的 glTF 导入器不支持它** ——
   贴图 UV 会完全错位。所有 UV 变换必须烘进 UV 本身。

**核验手段**：本机没有 Godot，视觉核验靠 `models-3d/tools/glb_preview2.py`
（纯标准库 GLB 解析 + 软件光栅化，支持读 emissive 通道并按 Godot 的
「不受光」口径着色）。它与 Godot 的行为差异只有光照一项，其余（UV、贴图、
通道、几何）都一致。**Godot 侧仍需实机截图确认。**


排查用的 API 探针：`tools/probe_aabb.gd`（`--headless --script res://tools/probe_aabb.gd`）。
Godot 4.7 的 `MeshInstance3D` 只有 `get_aabb()`（局部空间），没有 `aabb` / `global_aabb` /
`effective_aabb` / `get_transformed_aabb`——别猜，跑探针。

## P2 渲染：赛璐璐化做到哪一步，天花板在哪

新增 `scripts/toon.gd` + `assets/toon_outline.gdshader`（倒角描边 inverted hull，挂 `next_pass`）。
开关：`--toon=0|1|2`、`--outline=0|1`、`--outline-width=<米>`、`--cam=<米>`。

**4.7 的硬限制**（`tools/probe_toon.gd`、`tools/probe_consts.gd` 向引擎实测，不是文档转述）：

| 想要 | 4.7 实际 |
|---|---|
| `shading_mode = Toon` | **不存在**，只剩 `Unshaded / Per-Pixel / Per-Vertex` |
| toon 分段控制 `diffuse_toon_level` / `diffuse_toon_expand` / `specular_toon_band` | **全部不存在**，分段位置引擎写死 |
| 内置描边 | 没有，只能 `next_pass` + 自定义 shader |
| 还能用的 | `diffuse_mode = Toon`(3)、`specular_mode = Toon`(1) / `Disabled`(2) |

**四变体实测**（`logs/p2_matrix.png`，3.2 m 近景）：

| 档 | 结果 |
|---|---|
| A `toon=0 outline=0` | 基线，半写实烘焙感 |
| B `toon=1 outline=0.02` | 阴影变硬，描边几乎看不见 |
| C `toon=1 outline=0.05` | 描边明显但偏粗 |
| D `toon=2`（不受光） | **失败**：黑色剪影；把 `albedo_color` 钉白、关掉顶点色通道后变成过曝白+黑斑（`logs/p2_D2.png`）。当前贴图上这档不可用 |
| 定档 | `toon=1` + `outline-width=0.03`（`logs/p2_final_close.png` / `p2_final_wide.png`） |

性能：24 NPC 同屏开描边后，draw call 105 → 148，`[perf]` 序列仍是 **60 fps**。
（更正一处：`RENDER_TOTAL_PRIMITIVES_IN_FRAME` 统计的是提交的索引/顶点数，
不是三角数——24 NPC 的真实三角数是 287,990，描边+阴影会让这个数乘到 6 倍左右。
之前把它当"图元/面数"写，口径偏了。）HUD 偶发显示 29，是描边首次编译的瞬时采样。

**天花板说清楚**：描边和色阶加得上，但角色仍读作"半写实"——Hyper3D 的 `shaded` 档把光照
烤进了 albedo，着色器改不了材质本身。要真做到立绘那种二次元平涂，必须走 B 路线重出几何与
**未打光的贴图**；P2 到此为止。

## P3 大世界：高度场 → 网格 → 地形跟随

新增 `shared/terrain.gd`（从 `../shared/` 拷入，权威源不变）、`scripts/terrain_world.gd`、
`assets/terrain3d.gdshader`、`tools/probe_surface.gd`。

**口径决定**：移动权威是**地形数据**，不是物理碰撞。XZ 由 `is_blocked()/in_world()` 裁决，
Y 直接取 `height_at()`。理由：`SLOPE_BLOCK=0.115` 是按"每格 1.25 m 高差"设计的，
若让角色去撞网格，陡度就同时取决于 `HEIGHT_SCALE` 这个纯视觉参数——看到的山和撞到的山又分家，
正是 `terrain.gd` 文件头点名要消灭的 bug。物理只管跳跃重力。

实测：

| 项 | 值 |
|---|---|
| 网格 | 72,962 三角 / 36,864 顶点（192×192 格中心） |
| bake | 1.5 s（与 2D 时代同量） |
| 阻挡 / 水体 / 深水 | 1.82% / 1.75% / 1.59% |
| 高程分位 | p05=0.357 p50=0.669 p90=1.0，总起伏 24.2 m（HEIGHT_SCALE=30） |
| 分带 | 全球岩 42.1% 雪 37.3%；但 **r≤30 m 绿 84.5%、r≤60 m 绿 75.4%、雪 0%** |
| 性能 | 24 NPC + 地形 + 描边：60 fps，draw call 150–186 |

配色阈值**逐条对齐 `../shared/ground.gdshader`**（岩看 `rockf=smoothstep(0.52,0.80,h)`，
雪要同时过高程线与岩层线），只在进 3D 前整体乘 `PALETTE_SCALE`：2D 色板是"无光照直接显示"
的值，3D 还要再乘一次光照，不压就会在向阳面顶到 1.0 被削成白。

> **更正一处文档漂移**：这一段原来写的是 `PALETTE_SCALE=0.72`，而 `terrain_world.gd:83`
> 实际是 **`0.62`**。以代码为准（文档改成 0.62）。为什么从 0.72 变成 0.62 我**查不出来**——
> `Enlil Continent/` 整棵树没被 git 跟踪（`git ls-files` 返回 0），没有历史可比。
> 这条正是"未入库"的代价：数值改过，但改的理由丢了。

新增调试开关：`--tp=x,z`（瞬移）、`--topdown=<米>`（正射俯视）、`--fog=<密度>`、`--shadow=0`。

### 这一轮的过程错误，记下来当反面教材

排查"玩家脚下一片白斑"时，我连着给了三个解释——雪线阈值错、线性色调映射过曝、阴影/toon 量化——
**三个都错**，而且每个当时都"看起来有依据"。真相是 `--tp=` 只赋值了 `_tp`、忘了置 `_tp_set`，
于是"街面视角""北麓视角"的截图全是站在广场原点拍的，白斑就是石板广场本身。

发现矛盾的契机是两处数据对不上：HUD 报 `面=stone 地面=10.2 m`，而同一坐标的探针算出
`面=grass h=0.500`。同一份权威源不该有两个答案——**先怀疑仪器，别急着解释现象**。

## P4 地图资产：先手搓，把图生 3D 的坑留成插槽

图生 3D 通道当时被三件事同时卡死：AWS GPU 配额停在 `CASE_OPENED`、Vultr 账号月度限额
低于 A40 的 $1,250 投影价、scnet 智能体的控件在跨源 iframe 里且浏览器面板未开。
地图不能跟着停摆，所以 `scripts/asset_factory.gd` 用基本几何体把 5 栋建筑 + 4 种道具先搓出来。

三条设计约束，都是为了让这一步**将来能无痛替换**：

1. **绕序不推演**。`Parts.add()` 把 `PrimitiveMesh.surface_get_arrays(0)` 的索引数组
   **原样复制、只做偏移**，基本体自带的正确绕序不会被手算破坏。
   （顺带：`PrimitiveMesh.create_arrays()` 在 4.7.2 **不存在**，实测 `has_method` 为 false；
   但不渲染直接 `surface_get_arrays(0)` 就能拿到非空数组。）
2. **色板缩放不写第二份**。`PALETTE_SCALE` 从 `terrain_world.gd` 读，不在工厂里重抄。
   `ground.gdshader` 文件头点名的"水塘参数两边各写一份"就是这类 bug。
3. **GLB 优先**。每个资产先找 `res://assets/buildings/<kind>.glb`，找到就用、找不到才回落程序化。
   实测 `glb_hits=0`（目录还没有 glb），所以当前跑的是程序化分支。

### 占用图层：建筑必须挡人，但不碰权威场

移动权威是地形数据（见 P3），所以房子不挡人就会穿墙。做法是在 `terrain_world.gd` 加一层
独立的 `PackedByteArray occupancy`，`blocked()` 同时查权威场和它 ——
**没有写 `shared/terrain.gd` 一个字节**，守住了 P3 那两条口径。

A/B 实测（`--assets=0` vs 默认，5 anchors 相对 3 anchors）：

| 指标 | P3 基线 | 资产开 | |
|---|---|---|---|
| h_p05 / h_p50 / h_p90 | 0.3567 / 0.6692 / 1.0 | **逐项相同** | 高度场没动 |
| blocked_pct | 1.8229% | **1.8229%** | 可行走性没动 |
| water_pct / plaza_pct | 1.7470 / 0.3038 | **1.7470 / 0.3038** | 没动 |
| dirt_pct | 0.3337% | **0.4639%** | 路确实接到新建筑门口 |
| bake_ms | 1510 | 1636 | +8% |

### 已闭合：FPS=1 是我自己的测量错误，不是性能问题

上一版记录里写"所有截图都报 FPS 1、与 P3 的 60 fps 矛盾"。**根因找到了，而且是我的锅**：
`_shot_frames` 默认 90 且 `> 0`，所以即使传了 `--shot-seconds=10`，
`by_frames` 仍会先命中 —— 截图在第 90 帧就触发。后果有两个：

- `Engine.get_frames_per_second()` 那时还没稳定，HUD 报成 **1**；
- `[perf]` 要累计 2 秒 delta 才打印，于是**一行都没输出**（我一度以为是 `--perf` 没生效）。

修法：`--shot-seconds=` 一旦给出就把 `_shot_frames` 置 0，让秒数真正接管。
这也符合该参数自己的说明"改按墙钟秒数触发截图"。

修完后的真实读数（d3d12，Radeon 780M，同一机位）：

| | draws | prims | cpu_frame | fps |
|---|---|---|---|---|
| `--assets=0`（P3 基线） | 143 | 605,694 | 17.0 ms | **60** |
| 资产开（5 建筑 + 120 道具） | 303 | 632,360 | 17.1 ms | **60** |

**帧时间零增长**（都顶在 60fps 的 16.7 ms 上限），代价是 **+160 draw call**。
面数交叉验证也对得上：`asset_tris` 17,946 → 18,030，**+84 正好等于 market 补的屋顶 + 2 根柱子**。

### 已闭合：屋顶出檐与 market 缺顶

按出檐反解重算后复拍确认：house 屋顶**完整覆盖 footprint**，之前那两条米白墙顶带消失；
market 主体补上单坡屋顶后不再是平顶白盒；library 的 4 根立柱在正射下被屋顶遮住（符合预期）。

### 下一个真正的瓶颈：draw call

125 个资产 = +160 draw call，现在毫无压力，但**按建筑数线性增长**。
要把地图铺到 500+ 栋/上千道具，得先把 4 种道具合并成 **MultiMesh**（120 个实例 → 4 个 draw call），
建筑再按材质分组合并。这是已知路径，不是未知风险，但**别等到卡了才做**。

新增调试开关：`--assets=0`、`--props=<N>`、`--topdown-at=x,z`（俯视中心可挪，
否则边缘建筑永远拍不进画面）。
### 这一轮的过程错误

**面数预算是我拍脑袋写的**。清单里给 garden 预算 120 面，实际 504；bush 预算 48、实际 120。
总量仍然很小（17,946 面，叠在 72,962 面地形上），但"预算"一旦和实测差 4 倍就不该继续引用它。
实测值：house 300 / market 372 / library 276 / workshop 192 / garden 504 /
pine 126 / oak 216 / bush 120 / rock 80。

**两个几何缺陷是靠截图发现的，不是靠读代码**。第一版 house 的两块坡板写成"板长 2.35、
中心在 ±w*0.25"，水平投影只有 4.42 m，而墙宽 5.0 m —— 两侧各露 0.29 m 米白墙顶，
俯视里就是两条白带。第二版改成按出檐反解：`eave = w/2 + 0.45`、`slab_len = hypot(eave, rise)`。
market 更直接：主体**根本没写屋顶**，注释还写着"四根柱子"而代码只有两根。
读代码时这两处都"看起来没问题"。

**`--fog` 在正射俯视下会骗人**：俯视相机高 50 m，默认 `fog_density=0.004` 会把整幅画面糊成
一片奶白，误判成材质过曝。检查单体几何时要 `--fog=0.0006`。

### 还没闭合的一件事（架构层面，不是测量问题）

**占用图层只活在 3D 客户端，服务端仿真不知道这些房子存在。**

实测依据：`grep -iE "terrain|slope|blocked|move|walk" bridge/bridge_server.py` 只命中一行
`initial_buildings=8`（line 119）——那是**玩法层面的"建筑数量"**，不是空间占位。
也就是说 `terrain_world.gd` 里那张 `occupancy` 位图，玩家看得到、撞得到，
但 NPC 的位置是服务端推过来的，**服务端可以让他们从墙中间穿过去**。

这条是 [评估]，不是事实结论：我只确认了 bridge_server.py 里没有阻挡概念，
**没有确认 NPC 位置到底由哪个模块产生**（`grep` 没在该文件里找到 agent 位置的生成处，
说明仿真内核可能在 `demo/virtual_world.py` 那边）。要闭合它需要先做一件事：

> 查清 NPC 坐标的产生路径 → 决定建筑占位是"服务端权威"（NPC 绕行、玩家也按它撞）
> 还是"客户端权威"（NPC 不管，只挡玩家）。**两个都行，但不能像现在这样两边各一套。**

顺带一个已知偏差：`--props=0` 时 HUD 的 `挡人 156 格` 不变，因为占用只由 5 栋建筑写入，
道具按设计**不写占用**（否则 120 棵树会把可行走格切碎）。这是取舍，不是 bug。

## P5 建筑归位到服务端：把"两边各一套"合掉

### 先纠正上一轮那句错话

上一节写的是"服务端没有建筑概念"。**错了。** 实测：`demo/virtual_world.py:1159` 就在生成建筑
（`{"type": rng.choice([...5 种...]), "pos": (randint(0,size-1), randint(0,size-1)), "age": 0}`），
`:658` 居民还会自己盖房并带 `owner`，`:2299` 有一张 `BUILDING_STYLE` 逐类型色板，
`:1980` 的 `export_state()` 早就把 `buildings` 算进 `state_hash()`。
真实缺口只有一个：`bridge_server.py` 的 `snapshot()` 把这张表**丢掉了**，客户端只能自己编一份。

### 改了什么

1. `snapshot()` 加 `"b": [[type, gx, gy, owner|-1], ...]`，纯透传，不新增任何派生计算。
2. `main.gd` 拆成 `_sync_buildings()` / `_place_props()`：按 `b` 建楼、清并重写占用图层、
   再重铺道具（道具判据含占用，楼一动树就必须重铺，否则会扎进墙里）。
   用**指纹**判重，同一张表每 tick 只比字符串、不重建。
3. 三条数据源在 HUD 上分开显示：`建筑 13[桥接]` / `[离线]` / `[兜底]`。
   离线标记来自 `world_client` 快照自带的 `"_fake": true`——**不用 `client.offline` 判**，
   那个变量在 LIVE→断线→BACKOFF 之后不会被重置回 true，拿它判源会把兜底误报成桥接。
4. `asset_factory.gd` 的 `STYLE` 逐类型取色取高，数值直接抄 `BUILDING_STYLE`，
   存成 0-255 整数数组就是为了让脚本能比。漂移检查：

   ```
   py -3.13 Enlil Continent/godot-world/tools/check_building_style.py   # 15 项全等，退出码 0
   ```

   反向验证过：把 library 的 h 改成 99、删掉 garden、加一个 tower，脚本分别报
   `DRIFT / MISS / EXTRA` 并退 1；表抽不出来退 2。**没做这一步的话，"检查通过"四个字不值钱。**

### 确定性：不靠注释，靠跑

`bridge_server.py` 文件头写着"快照是派生态，不影响世界可复现性"——那只是注释。
`Enlil Continent/bridge/prove_snapshot_readonly.py` 用三条判据把它变成事实：

```
py -3.13 Enlil Continent/bridge/prove_snapshot_readonly.py --warmup 200 --steps 30
[ok ] 判据1 同一对象 50 次 snapshot 前后哈希不动  13004dc9e830e4d9
[ok ] 判据2 穿插 30 次 snapshot 的轨迹与纯净演化终态哈希相等 92fe871365ee653f
[ok ] 判据3 三个进程（PYTHONHASHSEED 默认/0/1）终态哈希一致
```

判据 2 是关键：**同参数起局两次哈希先相等**（否则仿真本身不确定，测什么都白测），
再比"观测轨迹"和"纯净轨迹"的终态。面数也交叉对上了：
`b` 字段 13 条按类型乘实测面数 = 4188，引擎报 `bld_tris=4188`，逐项一致。

（顺带一个环境事实：`python` 在这台机器上指向 `C:\Program Files\JoyClaw\resources\python-win\python.exe`，
它的 stdlib 缺 `_socket`，`import asyncio` 就炸。跑桥和跑探针一律用 `py -3.13`——
只有它有 pygame 2.6.1 + websockets 16.1。）

### 合掉之后立刻露出来的新问题：楼没有选址规则

服务端是 `randint` 撒点，**不看地形**。客户端原来用手工表掩盖了这件事，现在不敢掩盖了。
`main.gd` 里加了四角高差体检，实测（seed 42，warmup 300）：

| | 楼数 | 四角高差 ≥1 m | 最大 |
|---|---|---|---|
| 兜底手工表 | 5 | 4/5 | 5.05 m |
| 服务端表 | 13 | **13/13** | **16.96 m**（house @ (30,-4)，面=rock） |

`logs/p5_server_street.png` 拍到了后果：那栋 house 站在崖边上，地基板悬空在落差 17 m 的
断崖口。HUD 同时报 `阻挡=true`，说明占用图层是对的——**人撞得到一栋悬空的楼**。

两件事要分开定性：

- 悬空是**客户端几何问题**（楼按中心点高度刚性放置，不做地形拟合），改它零确定性风险。
- 落在崖上/岩上是**服务端语义问题**（选址不看地形），改它会动 `state_hash()`，
  而且必须做到**不额外消耗 RNG**，否则历史存档全废。

还有一条已知偏差：bake 的道路 anchors 仍是兜底表那 5 个点（bake 在 `_ready` 就完成，
那时第一个快照还没到），所以服务端楼**门口没有路**。`logs/p5_server_topdown.png` 里
路网孤零零在广场中间，楼散在外圈。要么首快照到达后重 bake（+1.5 s，且地形统计会变），
要么服务端把建筑坐标并进 anchors。这条还没定。

## P6 地形拟合：先修"悬空"，不碰服务端

上一节那栋悬在崖口的 house 归客户端修。三处改动，都在客户端：

1. `asset_factory.make(kind, sc, toon_mode, skirt := 0.0)`：建筑顶点累加完后按**本地 AABB**
   加一块 y∈[-skirt, +0.02] 的石基。取 AABB 而不是 `FOOT`，是因为 market 的前伸摊位
   （外伸 2.45 m）、library 的台阶和门廊立柱都伸到 `FOOT` 之外，只铺 `FOOT` 会留下悬空柱子。
   顶面抬 0.02 m 咬进建筑自带底板，避免共面。
2. `main.gd`：四角按**旋转后**的 footprint 采样（上一版采的是轴对齐四角，和实际朝向不符），
   楼立在**最高角**上，`skirt = 最高 − 最低 + 0.6`（0.6 是入土余量）。
3. 占用矩形改成旋转 footprint 的包围盒。不跟着放大就会新造一个"看得到、撞不到"：
   人能走进地基里。

### 实测（seed 42，warmup 300）

| | 兜底 5 栋 | 服务端 13 栋 |
|---|---|---|
| `bld_tris` | 1644 → **1704**（+60 = 5×12） | 4188 → **4344**（+156 = 13×12） |
| `blocked_cells` | 156 → **227** | 360 → **513** |
| `seat_spread_max` | 5.05 → **5.21** | 16.96 → **9.98** |
| fps | 60 | 60 |

面数增量正好等于"每栋 +12 三角（一个 box）"，和改动本身对得上。

### 更正上一节那个 16.96 m

那个数是**轴对齐四角**量的，楼实际是转过的。改成旋转四角后重测，
最坏那栋从 16.96 m 变成 **9.98 m**（house @ (30,-4)，yaw=61，面=rock）。
所以"落差 17 m 的断崖口"这句话我当时说重了，真实高差约 10 m。
方向没错（仍然是最坏的一栋），但量级我报错了。

### 修完还剩什么

**地基是块光板石头，高差大的地方很丑。** `logs/p6_server_street.png` 里那栋 house
底下是一根 10.6 m 高的灰方柱，读起来像"石塔上盖了间房"，不是地形贴合。
10 m 那栋和 8.7 m 那栋（house @ (-38,-12)）都属于这一类。
功能上对了（不再悬空、人也撞得到），观感上没解决。

**裙板只按 `FOOT` 四角取高。** 楼体内部若有更深的沟、或者 AABB 外圈比 `FOOT` 角点更低，
裙板底边仍可能露在地面之上。坡度极端时这条会复现悬空。

两条都还没做，等下一步定。


## P8 外部 CC0 资产：从"等生成通道"改成"先用现成的"

### 为什么改路线

图生 3D 三条通道全卡着（AWS GPU 配额 `CASE_OPENED`、Vultr 月度限额低于 A40 投影价、
scnet 那个 Hunyuan3D-2.1 实例的 `shape_generation` 提交两次都没拿到结果）。
**而我一开始就没先查现成 CC0 资产库** —— 这一步本来应该排在前面。

取到的包：Quaternius **Medieval Village MegaKit Standard**，100,025,527 字节，
`sha256 58c3e1b9713ee85749ade230c36e1195af5d96951435532b4411e993b46387bd`，
`zipfile.testzip()` 全条目通过。许可**两条独立来源**都确认 CC0：OpenGameArt 页面标注，
以及包内 `License_Standard.txt` 原文 `CC0 1.0 Universal (CC0 1.0) Public Domain Dedication`。

### 一条机器级事实：下载慢不是源站的问题

| 路线 | 实测 |
|---|---|
| `curl` 直连 | **17.1 KB/s**（45 秒只拿 769,690 字节） |
| `curl -x http://127.0.0.1:7877` | **700.7 KB/s**（3.0 秒拿满 2,097,152 字节） |

根因：**`curl` 只读 `HTTP_PROXY/HTTPS_PROXY` 环境变量，不读 Windows 注册表代理**。
本机注册表是 `ProxyEnable=1, ProxyServer=127.0.0.1:7877`，环境变量里只有 `NO_PROXY`，
所以我之前所有下载**一直是直连**。改走代理后 91 MB 用了 19.6 秒。

### 方案 C：只取几何，材质和色板都回到同源

外部件是 2048 PBR 写实贴图，和我们的平涂管线不在一个细节层级
（`logs/p7_cc0_close.png`：木箱读作"从别的游戏掉进来的物件"）。做法：

- `AF.Parts.base_material(toon_mode)` —— toon 配方**只写一份**，手搓件和 CC0 件都从这里取；
- `AF.cc0_color(name)` —— 只复用 AF 已有的共用色，不新造一套；
- `PALETTE_SCALE` 从 `terrain_world.gd` 读。

实测（40 件散布，d3d12 / 780M）：

| | 手搓 | CC0 方案 C |
|---|---|---|
| fps | 60 | 60 |
| draws | 156 | 147 |
| `asset_tris` | 7,260 | 6,536 |
| 形体 | 六棱锥，读不出是什么 | 木箱是箱子（1.08³ m），带板缝几何 |

第一版木件用 `BARK(0.40,0.30,0.22)`，再乘 0.62 只剩 `(0.25,0.19,0.14)` —— 渲出来是两块黑斑。
改成 `DIRT.lightened(0.06)` → `(0.457,0.387,0.294)` 才对。
**顺带抓到我自己写的死代码**：`cc0_color` 把 `wood` 放在 `fence` 前面，
而 `Prop_WoodenFence_Single` 两个词都含，于是 `fence` 分支永远走不到。

### 23 件按实测 AABB 分类，不是按文件名猜

`tools/probe_cc0.gd` 现在会枚举 `res://assets/props/Prop_*.gltf` 全量量一遍，
薄片判据是「最短边 < 0.35 m 且 最长/最短 ≥ 4」。结果：

| 角色 | 数量 | 内容 |
|---|---|---|
| `scatter` | 5 | Crate 1.08³/230、Brick1~4 0.26~0.40 m/94~126 |
| `line` | 3 | WoodenFence_Single/Extension1/Extension2，约 2.0 m × 0.84 × 0.11~0.12 |
| `landmark` | 1 | Wagon 1.95×1.53×4.02 m，1672 三角，只放 1 个 |
| `skip` | 14 | 见下，每件都有实测理由 |

`skip` 的理由：MetalFence 2744/3988 三角是木栅栏的 69~100 倍，要先进高频散布得先减面；
Chimney 高 3.0~3.18 m 要贴屋顶；Vine1/2/4 是 0.15~0.22 m 厚的藤牌、Vine5/6/9 宽到 2.3~4.14 m
的藤丛，都得贴墙，而且**底面比原点低 0.63~2.12 m**（探针 `SUNK` 标记），抬底边那步对它们是必需的；
Support 底 y=+1.21 是悬空支架；ExteriorBorder 三件高只有 0.13 m，脱离台基摆地上看不见。

### 栅栏：随机 yaw 是错的语义，街面视角才证得死

上一版给 0.12 m 厚的薄片随机朝向，正射下退化成画面上一条划痕。改成**沿所属建筑的同一个
yaw 成排摆、中间留 2.1 m 门洞**之后，段数从 9 提到 21（3 种线状件轮换）。

但**正射俯视判断不了它像不像围栏** —— 薄片从上面看必然是一条线，这既不是缺陷也不是过关证据。
所以加了 `--eye=x,z,tx,tz` 街面相机。`logs/p14_eye_side.png` 右侧那两段双横杆栅栏
**读得出来是栅栏**，这条才算闭合。

### 裙板从顶点 AABB 改成 FOOT × 1.15，实测面积

`tools/probe_skirt.gd` 量的（旧裙板 = 整件顶点 AABB，新裙板 = FOOT×1.15）：

| kind | 旧（含屋顶/台阶的 AABB） | 新 FOOT×1.15 | 面积变化 |
|---|---|---|---|
| house | 6.13 × 5.37 | 5.75 × 4.60 | −20% |
| market | 7.00 × 6.70 | 6.21 × 4.37 | **−42%** |
| library | 7.36 × 7.25 | 7.36 × 5.75 | −21% |
| workshop | 6.40 × 6.16 | 5.98 × 4.83 | −27% |
| garden | 5.29 × 5.29 | 5.29 × 5.29 | 0（本来就没出檐） |

**代价要认**：market 前摊（局部 +Z 到 2.45 m 外）和 library 三级台阶（到 1.65 m 外）
现在不在裙板范围内，坡度大时这两处会露缝。它们自身只有 0.18~0.9 m 高，先接受。

### FOOT 收成一份

`main.gd` 原来自己有一份 `FOOT` 表，`asset_factory` 的 builders 里又各写一遍 w/d。
现在：`AF.FOOT` 是唯一来源，builders 用 `foot_for(kind)` 取 w/d，`main.gd._foot()` 只是转发。
`BUILDINGS` 里已经失效的 `rot` / `foot` 两列同时删掉（朝向统一由网格坐标推）。

### 这一轮我自己踩的四个 API 坑，全部实测过

| 坑 | 症状 | 正解 |
|---|---|---|
| `MeshInstance3D.get_material_count()` | `Nonexistent function` | 4.x 按网格表面号用 `get_active_material(s)` |
| 在 `SceneTree._init()` 里 `add_child` 后读 `global_transform` | `!is_inside_tree()` | 工作挪到 `_initialize()` |
| `Camera3D` 先 `look_at()` 再 `add_child()` | **静默不改朝向**，相机一直朝 -Z，街面图里目标根本不在画面 | 先 `add_child` 再 `look_at` |
| `"..." % (a, b)` | `Parse Error: Expected closing ")" after grouping expression` | GDScript **没有元组字面量**，多参数一律用数组 `% [a, b]` |

第三条尤其阴险：它不报错，只是拍出来的东西不对。我第一版因此连出三张"栅栏看不见"的街面图，
差点得出"栅栏在街面也不可见"的错误结论。

### 还没闭合的

- **贴图仍在工程里**：`assets/props/` 32 MB、`.godot/imported` 28 MB。`material_override`
  只换绘制材质，PackedScene 仍带着原 `StandardMaterial3D` 和它引用的 15 张贴图，导出包照收。
  真要省得把贴图从资产包里剔掉。
- **教堂仍然没有**：包里唯一命中 `church|cathedral|chapel|tower|castle|temple|inn` 的是
  `Roof_Tower_RoundTiles`，一块屋顶件。
- **屋顶底面在街面渲染成近黑**（`logs/p14_eye_run.png` 顶部那块暗橄榄面）。
- **服务端选址规则**没定：楼还是 `randint` 撒在崖边、岩地上，最坏四角高差 9.98 m。
