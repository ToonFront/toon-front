shader_type canvas_item;
// Red at the screen edge when the player is badly hurt; `strength` 0 draws nothing.

uniform float strength : hint_range(0.0, 1.0) = 0.0;
uniform vec4 tint : source_color = vec4(0.75, 0.05, 0.04, 1.0);

void fragment() {
	float edge = smoothstep(0.35, 0.95, length(UV - vec2(0.5)) * 1.35);
	COLOR = vec4(tint.rgb, edge * strength * 0.75);
}
