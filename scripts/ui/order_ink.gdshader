shader_type canvas_item;
render_mode unshaded;

// The same paper grain drives both the haze and the bristles of the gold stroke.
uniform sampler2D grain : repeat_enable, filter_linear;
uniform vec2 extent;
uniform vec2 content;
uniform float highlight;
uniform float row_height;
uniform bool panel_mode = false;

float ink(vec2 p) {
	return texture(grain, p / 256.0).r - 0.5;
}
void fragment() {
	vec2 p = (UV - 0.5) * extent;
	vec2 half_size = content * 0.5;
	float t = mod(TIME, 256.0);
	vec2 drift = vec2(0.0, t * 2.0);
	vec2 flow = vec2(ink(p * 0.31 + drift), ink(p.yx * 0.38 + drift + 67.0));
	vec2 q = p + 27.0 * flow;
	float cloud = ink(q * 0.48 + drift) + 0.48 * ink(q * 1.2 + 2.0 * drift);
	float fleck = ink(p * 5.0);
	float dust = ink(p * 11.0);
	float rough = 8.0 * ink(p * 2.0) + 5.0 * fleck + 3.0 * dust;
	// A tilted, rounded ink wash with a dark centre for the lettering.
	vec2 d = abs(vec2(p.x + p.y * (panel_mode ? 0.0 : 0.092), p.y)) - half_size + vec2(21.0, 17.0);
	float edge = length(max(d, vec2(0.0))) + min(max(d.x, d.y), 0.0) - 37.0;
	float pigment = 1.0 - smoothstep(-5.0, 9.0, edge + rough + cloud * 10.0);
	float plume = smoothstep(0.54,1.07,abs(p.y)/half_size.y);
	float reach = mix(24.0,71.0,plume) + 26.0 * ink(p * 0.14 + drift);
	if (panel_mode) {
		edge += 7.0;
		reach = 26.0 + cloud * 8.0;
		pigment = 1.0 - smoothstep(-5.0, 9.0, edge + rough + cloud * 10.0);
	}
	float smoke = 1.0 - smoothstep(-10.0, reach, edge + cloud * 34.0 + rough * 0.45);
	float alpha = max(pigment, smoke * (0.74 - 0.18 * cloud));
	float spatter = smoothstep(0.26, 0.44, fleck + 0.35 * dust);
	alpha = max(alpha, spatter * (1.0 - smoothstep(2.0, 51.0, edge)));
	vec3 base = mix(vec3(0.055,0.068,0.081), vec3(0.014,0.083,0.101), pigment);
	base += vec3(0.018,0.023,0.024) * (cloud + fleck * 0.38 + dust * 0.22);
	base += vec3(0.095,0.077,0.046) * spatter * smoothstep(0.05,0.34,cloud);
	// Long, ragged brush hairs taper independently at each end.
	float y = p.y - highlight;
	float bristle = ink(vec2(p.x * 0.13, y * 6.8));
	float tip = abs(p.x + y * 0.32) - half_size.x - 9.0 + bristle * 35.0 + rough;
	float band = abs(y + p.x * 0.012 + 1.7 * ink(p * 0.4)) - row_height * 0.45;
	float paint = (1.0 - smoothstep(-4.0, 9.0, tip)) * (1.0 - smoothstep(-2.2, 2.0, band + rough * 0.45));
	vec3 gold = mix(vec3(0.54,0.395,0.157), vec3(0.73,0.586,0.267), clamp(0.67 + bristle * 0.25 + fleck * 0.24 - p.x / content.x * 0.55,0.0,1.0));
	base = mix(base, gold, paint);
	float fade = panel_mode ? 1.0 - smoothstep(38.0,63.0,max(abs(p.x)-half_size.x,abs(p.y)-half_size.y)) : 1.0 - smoothstep(0.435, 0.50, max(abs(UV.x - 0.5),abs(UV.y - 0.5)));
	alpha = max(alpha, paint) * fade;
	COLOR = vec4(base, alpha);
}
