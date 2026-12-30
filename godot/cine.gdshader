shader_type canvas_item;
// Foto cinematografica: sujeto y fondo son dos telas continuas que se mueven segun su
// profundidad, y se unen con un contorno suave. Proyecto de Rpower.

uniform sampler2D sujeto : filter_linear, repeat_disable;   // RGBA
uniform sampler2D fondo : filter_linear, repeat_disable;
uniform sampler2D telas : filter_linear, repeat_disable;    // r: sujeto, g: fondo
uniform float aspecto = 1.5;
uniform float pantalla = 1.7778;
uniform bool llenar = true;
uniform vec2 vista = vec2(0.0);
uniform float opacidad = 1.0;
uniform float foco = 0.5;
uniform float relieve = 0.0;
uniform float lente = 0.0;
uniform float aumento = 1.0;
uniform vec2 encuadre = vec2(0.0);

float capa(float d) {
	return d * (1.0 + relieve * (d - 1.0));
}

vec2 tela(vec2 p, bool del_sujeto) {
	vec2 x = p;
	for (int i = 0; i < 6; i++) {
		vec2 d = textureLod(telas, x, 0.0).rg;
		x = p - vista * (capa(del_sujeto ? d.r : d.g) - capa(foco));
	}
	return x;
}

void fragment() {
	float r = pantalla / aspecto;
	vec2 q = UV - 0.5;
	bool cubrir = llenar && min(r, 1.0 / r) > 0.65;
	if ((r > 1.0) != cubrir) { q.x *= r; } else { q.y /= r; }
	vec2 p = q / aumento + 0.5 + encuadre;
	vec2 pf = tela(p, false);
	vec3 c = textureLod(fondo, pf, 0.0).rgb;
	if (lente > 0.01) {
		for (int i = 0; i < 24; i++) {
			float g = 2.399963 * float(i);
			c += textureLod(fondo, pf + vec2(cos(g), sin(g) * aspecto) * 0.006 * lente * sqrt((float(i) + 0.5) / 24.0), 0.0).rgb;
		}
		c /= 25.0;
	}
	vec4 s = textureLod(sujeto, tela(p, true), 0.0);
	// Orilla de la foto suavizada, cuando no llena la pantalla
	vec2 fuera = (0.5 - abs(q)) / fwidth(q);
	COLOR = vec4(mix(c, s.rgb, s.a), cubrir ? 1.0 : clamp(min(fuera.x, fuera.y) + 0.5, 0.0, 1.0));
	COLOR.a *= opacidad;
}
