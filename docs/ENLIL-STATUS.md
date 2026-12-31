# 恩利尔大陆 · 事实基线

> 版本 v1.0 ｜ 2026-12-13 ｜ 作者：从代码与验收截图反向核对得出，不是转述
> 用途：后续每一轮开工前先读这一页。凡与 `godot-world/README.md` 冲突，以本页的核对日期为准。
> 核对方式：读 `scripts/*.gd` 源码 + 数 `logs/*.png` 时间戳 + 实测 `assets/` 体积。
> **凡标 `[未验]` 的项，都是读代码推不出、必须跑起来才知道的。**

---

## 一、这条线的坐标系

```
demo/                         仿真内核（Python）。权威：世界状态、建筑表、NPC 坐标、玩家位阶
  └─ bridge/bridge_server.py  只读广播（WebSocket，默认 8766），snapshot() 派生快照
Enlil Continent/
  ├─ godot-world/             3D 客户端（Godot 4.7.2）。权威：呈现、地形、占用、资产几何
  ├─ assets-2d/  art/         2D 立绘与传奇人物图（3D 端的贴图来源之一）
  ├─ assets-py/  assets-src/  图生 3D 源图与中转
  ├─ models-3d/               图生 3D 管线（.gitignore，产物不入库）
  └─ bridge/                  桥接脚本与只读性证明
```

依赖方向是 **Enlil → demo**。客户端消费仿真，反向不成立（协议注释：绝不回写 world 状态）。

---

## 二、3D 客户端能跑什么（已建成）

代码规模：3468 行 GDScript（`main.gd` 1367 / `asset_factory.gd` 840 / `terrain_world.gd` 431 / `player.gd` 138 / `world_client.gd` 167 / `character.gd` 117 / `toon.gd` 47 / `shared/` 361）。

| 层 | 内容 | 关键位置 |
|---|---|---|
| 地形 | 高度场 192×192 格，72,962 三角；移动权威是地形数据不是物理碰撞 | `terrain_world.gd`、`shared/terrain.gd` |
| 渲染 | 赛璐璐：`toon=1` + 描边 `inverted hull` 0.03 m，线性色调映射 | `toon.gd`、`toon_outline.gdshader` |
| 桥接 | 只读 WebSocket，断线指数退避 5 次后降级本地假数据 | `world_client.gd` |
| 建筑 | 服务端下发 `b` 字段（`[type,gx,gy,owner]`），指纹判重，不重建 | `main.gd:_sync_buildings` |
| 地形拟合 | 按旋转后 footprint 四角取最高点落位，裙板 = FOOT×1.15 | `main.gd:_seat_imported_building` |
| 占用 | 独立 `PackedByteArray`，不写 `shared/terrain.gd` 一个字节 | `terrain_world.gd:occupancy` |
| 景观 | 8 类：church / well / bridge / grave / windmill / watchtower / millstone / archway | `asset_factory.gd:STYLE_SCENERY` |
| 景观选址 | 沿路优先（`_find_on_road`）、旋转占地互斥（`_area_free`）、桥按水体找跨（`_find_bridge`） | `main.gd:606-731` |
| 动画 | 风车叶片 4.2 rpm（老式风车典型值），`--spin=0` 可关 | `main.gd:_spinners` |
| 资产 | 5 类手搓建筑 + 120 道具 + 48 段 CC0 栅栏 + 1 地标马车 + 2 件图生 3D | `main.gd:62-101` |
| 角色 | 玩家男/女金发版（24k 三角）、NPC 通用 LOD1（12k、52 骨 4 段动作）、4 个职业专属静态 glb 模型、4 个手搓全身原型（elder/guard/scholar/villager） | `assets/chars/`、`scripts/asset_factory.gd` |
| 工具 | 11 个 Godot 探测脚本 + 2 个一致性检查（`check_building_style.py` / `check_gdscript.py`） | `godot-world/tools/` |

**最近一次全量实测（`logs/p31_server.png`，2026-12-08 02:42，bridge 已连）**

```
tick 300 · 存活 30 · 画面 NPC 30（36.0 万三角）
资产：建筑 13[桥接] · 景观 8 · 道具 40[CC0] · 栅栏 48 · 地标 1 · 生成 4 · 17.7 万三角 · 挡人 861 格
FPS 60 · 地面=20.4 m · 面=stone · 阻挡=false · 界内=true
```

数值随 seed 与探针位置变化，**不是常量**。引用时必须带 seed 与 tick。

**离线兜底实测（`--eye=-14,-3,-14,-10`，2026-12-13，无 bridge）**

```
[terrain] bake_ms=1624 terrain_tris=72962 blocked_pct=1.8229 dirt_pct=0.4639 rise_m=48.47
[seat] house @ (-14,-10) yaw=137 占地高差 4.0 m 面=dirt
[scenery] 7/8 件 tris=4040 桥=有 路=没找到能压的路
[assets] bld_src=兜底 buildings=5 bld_tris=16060 scenery=7 asset_tris=114400 blocked_cells=300
         seat_spread_max=5.92 prop_glb=120
[eye] (-14,-3) 高 32.29 → 看 (-14,-10) 高 28.67
[perf] fps 60 draws 480 prims 760630 cpu_frame 18.3–26.0 ms
```

两处与上表不一致，以这次为准：

- **景观只落到 7/8**，缺 `archway`。日志给的理由是 `路=没找到能压的路` ——
  离线兜底的 anchors 只有 5 个点、路网太短，`_find_on_road` 筛不出拱门的位置。
  接上 bridge 后楼多了路会长，但这说明**景观数量依赖路网长度**，不能当常量引用。
- **挡人格数是 300**（`blocked_cells`）而非 861：861 是服务端 13 栋那次（`p31`）的数，
  5 栋兜底是 300 + `occ_cells=445`。两个口径不是一回事。

---

## 三、缺什么（按缺口严重度排）

| # | 缺口 | 佐证 | 性质 |
|---|---|---|---|
| 0 | **4 个职业 NPC 的 `.glb.import` 未入库** | `cd9aa78` 只提了 glb 与贴图；`git status` 显示 4 个 `.glb.import` 仍 untracked（已改为 `embedded_image_handling=3`，不再抽取 `_crop.png`）。缺它则 `main.gd:126` 的 `preload` 解析失败，**整个客户端起不来** | 阻断性 |
| 1 | **交互层全空**：对话 / 交易 / 任务 | `grep -riE "dialog\|dialogue\|trade\|quest" scripts/*.gd` 只命中 2 条注释 | 功能空白 |
| 2 | **音效全空** | 全工程 `grep AudioStream` 零命中；`assets/` 无音频目录 | 功能空白 |
| 3 | **新手引导全空** | HUD 只有一行静态键位提示（`main.gd:1158`） | 功能空白 |
| 4 | **服务端建筑不选址** | `demo/virtual_world.py:1161` `_rng.randint(0, size-1)`，不看地形 | 语义缺陷 |
| 5 | **出生点随机** | `p31_server.png`：玩家在 20.4 m 雪崖上；`p32` 机位则在绿带 —— 落哪条分带全看运气 | 体验缺陷 |
| 6 | **裙板方柱** | **已改善（P38）**：5×5 分级台基 + 楼体下沉 30% + `FOOT_GLB` 实测表；`blocked_cells` 300→249，台基宽度从 5.75 m 收到 4.65 m。3 m 以上落差处仍是一面墙（根因是选址） | 已缓解 |
| 6b | **`FOOT_GLB` 是手抄实测表** | 换新 glb 不同步就会重新虚胖；彻底解要运行时读 `get_aabb()`，但占用在 load 之前就要标 | 维护债 |
| 7 | **地形色偏薄荷绿** | `p32_roof_eye.png`：HUD 报 `面=stone`，画面是浅青绿波浪，远山灰紫 | 观感缺陷（未定位） |
| 8 | **包体含无用贴图** | `assets/props` 36 M + `.godot` 108 M；CC0 件已 `material_override` 但原 `StandardMaterial3D` 与 15 张贴图仍在 PackedScene 里 | 体积债 |
| 9 | ~~屋顶底面街面近黑~~ | **未复现**（`p32` 两机位均为正常红瓦），但旧机位坐标已失，无法宣布已修复 | 降级为观察项 |

---

## 四、怎么验（可直接粘的命令）

**环境事实**（这台机器，逐条实测）：`python` 指向 JoyClaw 自带的解释器，缺 `_socket`，`import asyncio` 会炸。跑桥与探针一律用 `py -3.13`（Python 3.13.14 + pygame 2.6.1 + websockets 16.1）。

**首次运行先导入资源**（缺了会以"脚本解析失败"的形式挂住，不报缺文件）：

```bash
# 0. 补 .import（新落的 glb 没有 .import 时，main.gd 的 preload 会在解析期失败）
"C:/Users/q3265/AppData/Local/Godot/Godot_v4.7.2-stable_win64_console.exe" \
  --headless --path "Enlil Continent/godot-world" --import
```

```bash
# 1. 起桥（另开终端，不关）
py -3.13 Enlil Continent/bridge/bridge_server.py --port 8766

# 2. 起客户端
"C:/Users/q3265/AppData/Local/Godot/Godot_v4.7.2-stable_win64_console.exe" \
  --path "Enlil Continent/godot-world"

# 3. 自动截图验收（--quit-after 是保险：main.gd 解析失败时进程会静默挂住）
"C:/Users/q3265/AppData/Local/Godot/Godot_v4.7.2-stable_win64_console.exe" \
  --path "Enlil Continent/godot-world" --quit-after 900 -- \
  --shot=logs/pXX_name.png --shot-seconds=8 --perf

# 4. 街面视角（相机 (x,z) 眼高 1.6 m 看向 (tx,tz)）
#    --fog 必须调小，否则正射/远景会被雾糊成奶白，误判成材质过曝
... --eye=-14,-3,-14,-10 --fog=0.0006

# 5. 一致性检查（改规则后必跑，退 0 才算过）
py -3.13 "Enlil Continent/godot-world/tools/check_building_style.py"
py -3.13 "Enlil Continent/godot-world/tools/check_gdscript.py"

# 6. 只读性证明（改 bridge 后必跑）
py -3.13 "Enlil Continent/bridge/prove_snapshot_readonly.py" --warmup 200 --steps 30
```

**验收纪律**：README 里那条教训值得反复引用 —— 出现"同一份权威源两个答案"时，**先怀疑仪器，别急着解释现象**。P3 那轮连给三个错误解释，真相是 `--tp=` 忘了置 `_tp_set`，三张"街景"全是站在原点拍的。

---

## 五、文档债务清单

| 文档 | 状态 | 处置 |
|---|---|---|
| `godot-world/README.md` | 标题仍写"P1 骨架"，正文写到 P8，实际到 P31 | 本次已补 `P9–P31` 节 + 复查表 |
| `docs/GAME-ROADMAP.md` | v1.1 基线是**已删除**的 `godot-2d/`，P0-1「四向精灵表」在 3D 下永不需要 | 本次重写为 v2.0 |
| 根 `README.md` / `README-zh.md` | 只描述宪法/法律/桥三级栈与 Python 演示，不含 3D 客户端 | 待补，未动 |
| `logs/*.png` | 136 张，P9–P31 共 23 轮无任何文字记录 | 已由本页与 README 新节回填要点 |
