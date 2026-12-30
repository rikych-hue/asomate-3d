shader_type canvas_item;
// Fondo de color en movimiento lento para la pantalla de inicio.
void fragment() {
	vec2 p = UV * vec2(1.7778, 1.0);
	float t = TIME * 0.12;
	vec3 c = vec3(0.03, 0.03, 0.08);
	c += vec3(0.05, 0.32, 0.95) * exp(-3.0 * length(p - vec2(0.35 + 0.18 * sin(t), 0.30 + 0.12 * cos(t * 1.3))));
	c += vec3(0.62, 0.16, 0.85) * exp(-3.2 * length(p - vec2(1.45 + 0.15 * cos(t * 0.9), 0.35 + 0.16 * sin(t))));
	c += vec3(0.02, 0.62, 0.68) * exp(-3.4 * length(p - vec2(0.95 + 0.22 * sin(t * 0.7), 0.98)));
	c += (fract(sin(dot(FRAGCOORD.xy, vec2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
	COLOR = vec4(c, 1.0);
}
