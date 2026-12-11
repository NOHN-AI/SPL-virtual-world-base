shader_type spatial;
// P3 地形着色：顶点色来自 terrain.gd 的 h/w/r（唯一数据源），这里只做
//   ① 赛璐璐受光 ② 2D 那份已验收的 fbm 细节 ③ 水流。
//
// 细节层照抄 shared/ground.gdshader 的噪声函数与系数（hash21/vnoise/fbm 逐行一致）。
// **只搬了乘性层**（mottle/stroke/bigshade/fine）：2D 里那些加性层（tuft/grain/brush/blade
// 是往草地上点绿）在这里拿不到"这一格是不是草地"的信息，直接加会把雪和岩也染绿。
// 要做就得把地表拆成草地/岩雪两个 surface 或加第二个顶点通道 —— 见 README。
render_mode diffuse_toon, specular_disabled, cull_back;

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
	vec3 col = COLOR.rgb;
	float water = COLOR.a;

	// 世界米制坐标（2D 里是 w，量纲一致，所以噪声频率可以直接沿用）
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 w = wp.xz;

	// ---- 乘性细节：来自 2D，系数逐项照抄 ----
	float mottle = fbm(w * 2.6, 2);
	float stroke = fbm(w * 9.5, 2);
	float bigshade = fbm(w * 0.34 + vec2(11.0, 23.0), 2);
	float fine = fbm(w * 7.0, 2);
	col *= 0.86 + 0.26 * mottle;
	col *= 0.90 + 0.22 * stroke;
	col *= 0.93 + 0.17 * bigshade;
	col *= 0.88 + 0.26 * fine;

	// 水面别被上面那几层斑驳带花
	float ws = smoothstep(0.30, 0.62, water);
	col = mix(col, COLOR.rgb * (1.06 + 0.10 * (sin(w.x * 0.9 + TIME * 1.6) * 0.5
		+ sin((w.y - TIME * 2.2) * 1.3) * 0.5)), ws);

	// 陡坡压暗，避免平涂在大坡面上糊成一片
	float steep = 1.0 - clamp(NORMAL.y, 0.0, 1.0);
	col = mix(col, col * 0.86, smoothstep(0.28, 0.55, steep));

	ALBEDO = col;
	ROUGHNESS = 0.95;
	METALLIC = 0.0;
}
