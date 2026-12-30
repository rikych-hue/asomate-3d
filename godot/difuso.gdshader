shader_type canvas_item;
// Desenfoque muy amplio de una miniatura. Proyecto de Rpower.

void fragment() {
	vec3 c = vec3(0.0);
	float peso = 0.0;
	for (int i = -5; i <= 5; i++) {
		for (int j = -5; j <= 5; j++) {
			float w = exp(-float(i * i + j * j) / 10.0);
			c += textureLod(TEXTURE, clamp(UV + vec2(float(i), float(j)) * 0.6 * TEXTURE_PIXEL_SIZE, 0.0, 1.0), 0.0).rgb * w;
			peso += w;
		}
	}
	COLOR = vec4(c / peso * 0.5, 1.0);
}
