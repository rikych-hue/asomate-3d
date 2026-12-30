shader_type canvas_item;
// Vidrio esmerilado con esquinas redondeadas. Proyecto creado por Rpower.
uniform sampler2D pantalla : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec2 medida = vec2(100.0);
uniform float radio = 28.0;
uniform vec4 tinte : source_color = vec4(0.11, 0.11, 0.13, 0.62);

void fragment() {
	vec2 q = abs((UV - 0.5) * medida) - medida * 0.5 + radio;
	float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radio;
	vec3 c = vec3(0.0);
	vec2 px = SCREEN_PIXEL_SIZE * 14.0;
	for (int x = -1; x <= 1; x++) {
		for (int y = -1; y <= 1; y++) {
			c += textureLod(pantalla, SCREEN_UV + vec2(float(x), float(y)) * px, 4.5).rgb;
		}
	}
	c /= 9.0;
	float gris = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(vec3(gris), c, 1.5);                       // color mas vivo, como en iOS
	c = mix(c, tinte.rgb, tinte.a);
	float suave = fwidth(d);
	c += 0.16 * smoothstep(1.6, 0.0, abs(d + 0.8));    // filo de luz
	COLOR = vec4(c, 1.0 - smoothstep(-suave, suave, d));
}
