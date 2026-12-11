shader_type canvas_item;

// 程序化等距地面：草地 / 土路 / 石板广场 / 溪流 / 水潭 / 高山雪线 / 远山雾化。
//
// 地貌的**宏观分布**（高程、水体、路面）不再由本文件解析式生成，
// 而是采样 terrain.gd 烘出来的那张场纹理（R=高程 G=水体 B=路面 A=岩雪线）。
// 原因：碰撞、减速、脚步材质、NPC 游走都查同一份数组；
// 以前水塘参数在这里和 main.gd 各写一份，靠人肉对齐，会出现"看到的山和撞到的山不是同一座"。
// 本文件只保留**细节**（笔触、颗粒、砖缝、青苔、水面反光）——那些不参与物理。

uniform sampler2D terrain : filter_linear, repeat_disable;

uniform vec2 cam_offset = vec2(0.0, 0.0);
uniform vec2 screen_size = vec2(1280.0, 720.0);
uniform float ppm = 64.0;
uniform float world_m = 240.0;          // 与 Terrain.WORLD_M 一致

uniform vec3 grass_dark : source_color = vec3(0.416, 0.706, 0.353);
uniform vec3 grass_mid : source_color = vec3(0.573, 0.843, 0.463);
uniform vec3 grass_light : source_color = vec3(0.714, 0.918, 0.573);
uniform vec3 dirt_dark : source_color = vec3(0.714, 0.596, 0.435);
uniform vec3 dirt_light : source_color = vec3(0.855, 0.749, 0.573);
uniform vec3 water_col : source_color = vec3(0.310, 0.643, 0.788);
uniform vec3 water_edge : source_color = vec3(0.541, 0.816, 0.898);
uniform vec3 rock_dark : source_color = vec3(0.380, 0.372, 0.412);
uniform vec3 rock_light : source_color = vec3(0.618, 0.608, 0.648);
uniform vec3 snow_col : source_color = vec3(0.930, 0.948, 1.000);
uniform vec3 haze_col : source_color = vec3(0.700, 0.760, 0.840);
uniform float vignette = 0.20;
uniform float haze_amount = 0.62;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p, int oct) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 6; i++) {
		if (i >= oct) { break; }
		v += amp * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.7);
		amp *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 sp = (UV - 0.5) * screen_size + cam_offset;
	float wx = sp.x + 2.0 * sp.y;
	float wy = 2.0 * sp.y - sp.x;
	vec2 w = vec2(wx, wy) / ppm;                 // 世界米制坐标（与 IsoUtil.to_world 同式）

	vec2 tuv = (w + world_m * 0.5) / world_m;
	vec4 tv = texture(terrain, tuv);
	float elev = tv.r;                            // 高程 0..1
	float water = tv.g;                           // 水体 0..1
	float roadf = tv.b;                           // 路面：>0.85 石板，0.25..0.85 土路
	float rockf = tv.a;                           // 岩雪线

	// --- 草地基色：低频色块 + 中频斑驳 + 高频笔触 ---
	float patch = fbm(w * 0.85, 3);
	float mottle = fbm(w * 2.6, 2);
	float stroke = fbm(w * 9.5, 2);
	vec3 col = mix(grass_dark, grass_mid, smoothstep(0.28, 0.70, patch));
	col = mix(col, grass_light, smoothstep(0.60, 0.94, patch) * 0.60);
	col *= 0.86 + 0.26 * mottle;
	col *= 0.90 + 0.22 * stroke;

	float bigshade = fbm(w * 0.34 + vec2(11.0, 23.0), 2);
	col *= 0.93 + 0.17 * bigshade;

	float tuft = smoothstep(0.74, 0.94, fbm(w * 14.0, 1));
	col += vec3(0.055, 0.060, 0.026) * tuft;

	float grain = fbm(vec2(w.x + w.y, w.y - w.x) * 5.5, 1);
	col += vec3(0.030, 0.036, 0.016) * smoothstep(0.60, 0.85, grain);

	float bare = smoothstep(0.56, 0.80, fbm(w * 1.7 + vec2(31.0, 12.0), 2));
	col = mix(col, mix(dirt_dark, dirt_light * 0.9, 0.45), bare * 0.34);

	float fine = fbm(w * 7.0, 2);
	float brush = fbm(w * 5.2 + vec2(3.0, 7.0), 2);
	col *= 0.88 + 0.26 * fine;
	col += vec3(0.034, 0.038, 0.016) * smoothstep(0.54, 0.80, brush);
	float blade = smoothstep(0.66, 0.90, fbm(vec2(w.x + w.y, (w.x - w.y) * 4.0) * 7.0, 1));
	col += vec3(0.018, 0.024, 0.010) * blade;
	col *= 0.97 + 0.06 * hash21(floor(FRAGCOORD.xy));

	// --- 高山：岩壁 → 碎石 → 雪线，按高程分层 ---
	float rock = smoothstep(0.10, 0.55, rockf);
	vec3 rk = mix(rock_dark, rock_light, fbm(w * 5.2, 2));
	// 岩面节理：沿等距方向的硬笔触
	float joint = smoothstep(0.44, 0.56, fbm(vec2(w.x * 3.2, w.y * 0.9), 2));
	rk *= 0.86 + 0.28 * joint;
	// 碎石坡（山脚到山腰的松散感）
	float scree = smoothstep(0.18, 0.42, fbm(w * 11.0 + vec2(5.0, 2.0), 2)) * rock;
	rk = mix(rk, rk * 1.16, scree * 0.5);
	col = mix(col, rk, rock * 0.92);

	float snow = smoothstep(0.78, 0.93, elev) * smoothstep(0.30, 0.62, rockf);
	vec3 sn = snow_col * (0.94 + 0.10 * fbm(w * 6.0, 2));
	col = mix(col, sn, snow);

	// 向阳/背阴：用高程梯度做假光照（南坡亮、北坡暗）
	float shade = (texture(terrain, tuv + vec2(0.0, 1.5 / world_m)).r
		- texture(terrain, tuv - vec2(0.0, 1.5 / world_m)).r);
	col *= clamp(1.0 - shade * 0.85, 0.80, 1.18);

	// --- 土路（采样路面场，不再解析式画蜿蜒） ---
	float dirt = smoothstep(0.25, 0.45, roadf) * (1.0 - smoothstep(0.80, 0.92, roadf));
	float wear = 0.62 + 0.38 * fbm(w * 3.4, 2);
	vec3 road_col = mix(dirt_dark, dirt_light, fbm(w * 4.4, 2));
	road_col = mix(road_col, road_col * 1.18, smoothstep(0.55, 0.95, fbm(w * 8.0, 1)) * 0.45);
	col = mix(col, road_col, dirt * wear * 0.94);

	// --- 石板广场 / 铺装区 ---
	vec2 gg = w * 0.95;
	float row = floor(gg.y);
	gg.x += mod(row, 2.0) * 0.5;
	vec2 gf = fract(gg);
	float seam = min(min(gf.x, 1.0 - gf.x), min(gf.y, 1.0 - gf.y));
	float grout = 1.0 - smoothstep(0.022, 0.062, seam);
	float brick_v = hash21(floor(gg));
	vec3 stone = mix(vec3(0.749, 0.729, 0.694), vec3(0.882, 0.863, 0.827), brick_v);
	stone *= 0.94 + 0.10 * fbm(w * 3.2, 2);
	stone = mix(stone, stone * 0.74, grout * 0.82);
	stone *= 0.94 + 0.10 * fbm(w * 8.0, 1);
	float moss = smoothstep(0.66, 0.90, fbm(w * 2.4 + vec2(4.0, 9.0), 2)) * grout;
	stone = mix(stone, vec3(0.514, 0.667, 0.388), moss * 0.55);
	stone *= 0.90 + 0.20 * fbm(w * 0.55 + vec2(7.0, 2.0), 2);
	float paved = smoothstep(0.85, 0.95, roadf);
	col = mix(col, stone, paved);

	// --- 溪流 + 水潭（采样水体场；水流沿 y 向下游推进） ---
	vec3 wcol = mix(water_col, water_col * 1.45, fbm(w * 2.2 + vec2(0.0, TIME * 0.06), 2));
	wcol += vec3(0.12, 0.14, 0.12) * smoothstep(0.58, 0.78,
		fbm(vec2(w.x * 5.0, w.y * 1.6 - TIME * 0.55), 1));
	float wet = smoothstep(0.18, 0.62, water);
	col = mix(col, wcol, wet);
	// 浅滩/岸线
	float bank = smoothstep(0.05, 0.22, water) * (1.0 - smoothstep(0.18, 0.40, water));
	col = mix(col, mix(col, water_edge, 0.55), bank * 0.85);

	// --- 远山雾化：靠世界边缘渐隐，替掉原来的硬切 ---
	float edge = smoothstep(0.60, 0.98, length(w) / (world_m * 0.5));
	col = mix(col, haze_col, edge * haze_amount);
	// 高海拔整体偏冷（远山在雾里会更淡）
	col = mix(col, haze_col, snow * edge * 0.55);

	// --- 屏幕暗角 ---
	vec2 vd = UV - 0.5;
	float vig = 1.0 - vignette * dot(vd, vd) * 1.6;
	col *= vig;

	COLOR = vec4(col, 1.0);
}
