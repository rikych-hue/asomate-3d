shader_type canvas_item;
// Proyecto creado por Rpower.
// Redibuja el cuadro desde un punto de vista movido, a partir de color + profundidad.

uniform sampler2D tex_y : filter_linear, repeat_disable;
uniform sampler2D tex_u : filter_linear, repeat_disable;
uniform sampler2D tex_v : filter_linear, repeat_disable;
uniform sampler2D tex_d : filter_linear, repeat_disable;

// Foto 3D (en pausa): profundidad fina, y profundidad y color de lo tapado
uniform sampler2D foto_d : filter_nearest, repeat_disable;
uniform sampler2D foto_fd : filter_nearest, repeat_disable;
uniform sampler2D foto_fc : filter_linear, repeat_disable;
uniform float mejora = 0.0;          // 0 = video en vivo, 1 = foto 3D

// 0 paralaje, 1 2D original, 2 mapa de profundidad
uniform int modo = 0;
uniform vec2 vista = vec2(0.0);      // desplazamiento de camara (joystick/mouse)
uniform float lente = 0.0;           // 0 a 1: desenfoque del fondo al irse a un lado
uniform float foco = 0.5;            // profundidad que queda sobre la pantalla
uniform float acercar = 0.04;        // recorte para esconder los bordes
uniform float aspecto_video = 1.7778;
uniform vec2 pantalla = vec2(1280.0, 720.0);
uniform bool llenar = true;           // recorta lo que sobra en vez de dejar franjas
uniform bool hay_video = false;

// "Mi look": lo ajusta cada quien en pausa. Estos valores son el look original.
uniform float relieve = 0.0;          // -0.8 a 0.8: separa mas el fondo o el frente
uniform float orillas = 1.0;          // 0 a 2: que tanto se funden los contornos
uniform float relleno = 1.0;          // 0 a 2: que tan difuso es el relleno en video

const int PASOS = 32;

float capa(float d) {
	return d * (1.0 + relieve * (d - 1.0));
}

vec3 color_en(vec2 p) {
	float y = 1.164 * (texture(tex_y, p).r - 0.0625);
	float u = texture(tex_u, p).r - 0.502;
	float v = texture(tex_v, p).r - 0.502;
	return clamp(vec3(y + 1.596 * v, y - 0.391 * u - 0.813 * v, y + 2.018 * u), 0.0, 1.0);
}

float prof(vec2 p) {
	return textureLod(tex_d, p, 0.0).r;
}

// Recorre las capas de cerca a lejos: la primera superficie que toca es la visible.
// Devuelve color y profundidad.
vec4 ver(vec2 uv, vec2 ofs) {
	float a = 1.0;
	float b = 1.0;
	float dif = prof(uv - ofs * (1.0 - capa(foco))) - 1.0;
	for (int i = 1; i <= PASOS && dif < 0.0; i++) {
		a = b;
		b = 1.0 - float(i) / float(PASOS);
		dif = prof(uv - ofs * (capa(b) - capa(foco))) - b;
	}
	for (int i = 0; i < 4; i++) {
		float m = 0.5 * (a + b);
		if (prof(uv - ofs * (capa(m) - capa(foco))) >= m) { b = m; } else { a = m; }
	}
	vec2 p = uv - ofs * (capa(b) - capa(foco));
	float largo = length(ofs);
	if (largo < 0.0005) {
		return vec4(color_en(p), b);
	}
	// Si choco con el costado de un objeto, ahi se veria el fondo. No lo conocemos: se
	// interpola con el fondo vecino, cada vez mas difuso al alejarse de lo que si se ve.
	vec2 paso = ofs / largo * 0.0025;
	vec2 orilla = p - paso;
	float lejos = prof(orilla);
	if (prof(p + paso) - lejos > 0.06) {
		orilla -= paso;
		vec2 hacia = orilla - (uv - ofs * (capa(lejos) - capa(foco)));  // del hueco al fondo visible
		vec2 lado = vec2(-hacia.y, hacia.x);
		vec3 suma = color_en(orilla) * 0.35;
		float peso = 0.35;
		for (int i = 0; i < 10; i++) {
			float t = (float(i) + 0.5) / 10.0;
			float s = (i % 2 == 0 ? 1.0 : -1.0) * (0.15 + 0.45 * fract(float(i) * 0.618)) * relleno;
			vec2 q = orilla + hacia * t * 1.5 + lado * s;
			float w = (1.0 - 0.6 * t) * (1.0 - smoothstep(0.03, 0.07, abs(prof(q) - lejos)));
			suma += color_en(q) * w;
			peso += w;
		}
		return vec4(suma / peso, lejos);
	}
	return vec4(color_en(p), b);
}

// Como ver(), pero exacta. Devuelve la posicion y si el rayo choco con el costado de
// un objeto: ahi en realidad se veria lo que hay detras.
vec4 trazar(sampler2D mapa, vec2 uv, vec2 ofs) {
	const int N = 96;
	float a = 1.0;
	float b = 1.0;
	float dif = textureLod(mapa, uv - ofs * (1.0 - capa(foco)), 0.0).r - 1.0;
	for (int i = 1; i <= N && dif < 0.0; i++) {
		a = b;
		b = 1.0 - float(i) / float(N);
		dif = textureLod(mapa, uv - ofs * (capa(b) - capa(foco)), 0.0).r - b;
	}
	for (int i = 0; i < 6; i++) {
		float m = 0.5 * (a + b);
		float dm = textureLod(mapa, uv - ofs * (capa(m) - capa(foco)), 0.0).r - m;
		if (dm >= 0.0) { b = m; dif = dm; } else { a = m; }
	}
	return vec4(uv - ofs * (capa(b) - capa(foco)), dif > 0.07 ? 1.0 : 0.0, b);
}

vec4 ver_foto(vec2 uv, vec2 ofs) {
	vec4 r = trazar(foto_d, uv, ofs);
	if (r.z < 0.5) {
		// El fondo pegado a un objeto trae restos de su contorno: usar el reconstruido.
		vec2 e = vec2(1.0, aspecto_video) * 0.0048;
		float junto = max(max(textureLod(foto_d, r.xy + vec2(e.x, 0.0), 0.0).r,
				textureLod(foto_d, r.xy - vec2(e.x, 0.0), 0.0).r),
				max(textureLod(foto_d, r.xy + vec2(0.0, e.y), 0.0).r,
				textureLod(foto_d, r.xy - vec2(0.0, e.y), 0.0).r));
		float resto = smoothstep(0.04, 0.07, junto - textureLod(foto_d, r.xy, 0.0).r);
		// Solo si la capa de atras es esta misma superficie, no lo que hay detras de ella.
		resto *= 1.0 - smoothstep(0.03, 0.06, abs(textureLod(foto_fd, r.xy, 0.0).r - textureLod(foto_d, r.xy, 0.0).r));
		vec3 c = color_en(r.xy);
		if (resto > 0.0) {
			c = mix(c, textureLod(foto_fc, r.xy, 0.0).rgb, resto);
		}
		return vec4(c, r.w);
	}
	r = trazar(foto_fd, uv, ofs);
	return vec4(textureLod(foto_fc, r.xy, 0.0).rgb, r.w);
}

vec4 muestra(vec2 p) {
	if (mejora <= 0.0) {
		return ver(p, vista);
	}
	vec4 f = ver_foto(p, vista);
	return mejora >= 1.0 ? f : mix(ver(p, vista), f, mejora);
}

// Contornos fundidos: solo donde hay un salto de profundidad se mezcla con los vecinos,
// con pesos de campana. El resto de la imagen queda igual de nitido.
vec3 fundido(vec2 p) {
	vec4 centro = muestra(p);
	vec2 r = vec2(1.0, aspecto_video) * 0.0013 * max(orillas, 0.3);
	vec4 suma = vec4(0.0);
	float cerca = centro.a;
	float lejos = centro.a;
	for (int i = 0; i < 4; i++) {
		float g = 0.785398 + 1.570796 * float(i);
		vec4 m = muestra(p + vec2(cos(g), sin(g)) * r);
		suma += m;
		cerca = max(cerca, m.a);
		lejos = min(lejos, m.a);
	}
	float corte = smoothstep(0.03, 0.09, cerca - lejos) * min(orillas * 2.0, 1.0);
	// Lente de retrato: lo lejano se desenfoca, sin mezclarse con lo cercano.
	float borroso = lente * smoothstep(0.55, 0.1, centro.a);
	if (borroso > 0.02) {
		vec3 suave = centro.rgb;
		float peso = 1.0;
		for (int i = 0; i < 10; i++) {
			float g = 2.399963 * float(i);
			float k = sqrt((float(i) + 0.5) / 10.0);
			vec4 m = muestra(p + vec2(cos(g), sin(g)) * vec2(1.0, aspecto_video) * 0.0042 * k * borroso);
			float w = 1.0 - smoothstep(0.05, 0.12, m.a - centro.a);
			suave += m.rgb * w;
			peso += w;
		}
		centro.rgb = suave / peso;
	}
	if (corte <= 0.0) {
		return centro.rgb;
	}
	vec4 cortos = vec4(0.0);
	for (int i = 0; i < 4; i++) {
		float g = 1.570796 * float(i);
		cortos += muestra(p + vec2(cos(g), sin(g)) * r * 0.55);
	}
	vec3 mezcla = (centro.rgb * 1.0 + cortos.rgb * 0.75 + suma.rgb * 0.4) / 5.6;
	return mix(centro.rgb, mezcla, corte);
}

void fragment() {
	// Llenar la pantalla, salvo que se perdiera mas de un tercio (videos verticales)
	float r = (pantalla.x / pantalla.y) / aspecto_video;
	vec2 q = UV - 0.5;
	bool cubrir = llenar && min(r, 1.0 / r) > 0.65;
	if ((r > 1.0) != cubrir) { q.x *= r; } else { q.y /= r; }

	vec3 c = vec3(0.0);
	if (hay_video && abs(q.x) <= 0.5 && abs(q.y) <= 0.5) {
		if (modo == 1) {
			c = color_en(q + 0.5);
		} else if (modo == 2) {
			c = vec3(prof(q + 0.5));
		} else {
			c = fundido(q / (1.0 + acercar) + 0.5);
		}
	}
	COLOR = vec4(c, 1.0);
}
