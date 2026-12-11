shader_type spatial;
// 倒角描边（inverted hull）：把顶点沿法线外推，只画正面剔除后的内壁。
// 挂在 StandardMaterial3D.next_pass 上，蒙皮由引擎自动接管（实测见 README）。
render_mode cull_front, unshaded, depth_draw_opaque;

uniform vec4 outline_color : source_color = vec4(0.045, 0.045, 0.07, 1.0);
uniform float outline_width : hint_range(0.0, 0.1) = 0.02;

void vertex() {
	VERTEX += NORMAL * outline_width;
}

void fragment() {
	ALBEDO = outline_color.rgb;
}
