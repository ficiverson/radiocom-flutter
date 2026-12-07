#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;

out vec4 fragColor;

const float T = 20.0;
const float TAU = 6.28318530718;
const float STRIP = 12.0;
const float STRENGTH = 80.0;
const float WOBBLE = 2.5;
const float EDGE = 0.06;
const float SAT = 1.35;
const float NOISEA = 0.08;
const float WARP = 0.05;
const float WARPSCALE = 7.0;
const float ABERR = 0.016;
const float VIGN = 0.25;
const float BLOOM = 0.4;
const float BLOOMR = 0.03;
const float BLOOMT = 0.7;

const vec3 BASE = vec3(0.0392, 0.1412, 0.4471);
const vec3 C0 = vec3(0.9176, 1.0, 0.0);
const vec3 C1 = vec3(0.0392, 0.1412, 0.4471);
const vec3 C2 = vec3(0.7020, 0.8980, 1.0);
const vec3 C3 = vec3(0.0, 0.0, 0.0);
const vec3 C4 = vec3(0.9176, 1.0, 0.0);

void consider(vec3 c, float w, inout vec3 bc, inout float bw, inout vec3 sc, inout float sw) {
  if (w > bw) { sw = bw; sc = bc; bw = w; bc = c; }
  else if (w > sw) { sw = w; sc = c; }
}

float blobW(vec2 uv, vec2 center, float sz) {
  float d = distance(uv, center);
  return exp(-(d * d) / (2.0 * sz * sz));
}

vec3 field(vec2 uv, float ph, float aspect) {
  vec3 bc = BASE; float bw = 0.05;
  vec3 sc = BASE; float sw = -1.0;
  float ax = aspect;
  vec2 p0 = vec2(0.45 * ax, 0.40) + vec2(0.20 * ax * cos(ph), 0.26 * sin(ph));
  vec2 p1 = vec2(0.55 * ax, 0.55) + vec2(0.24 * ax * cos(ph + 2.1), 0.24 * sin(2.0 * ph));
  vec2 p2 = vec2(0.50 * ax, 0.46) + vec2(0.26 * ax * cos(2.0 * ph + 1.0), 0.22 * sin(ph + 0.7));
  vec2 p3 = vec2(0.50 * ax, 0.54) + vec2(0.22 * ax * cos(ph + 3.3), 0.28 * sin(ph + 4.0));
  vec2 p4 = vec2(0.50 * ax, 0.50) + vec2(0.25 * ax * cos(ph + 5.0), 0.23 * sin(2.0 * ph + 1.5));
  consider(C0, blobW(uv, p0, 0.42), bc, bw, sc, sw);
  consider(C1, blobW(uv, p1, 0.40), bc, bw, sc, sw);
  consider(C2, blobW(uv, p2, 0.44), bc, bw, sc, sw);
  consider(C3, blobW(uv, p3, 0.42), bc, bw, sc, sw);
  consider(C4, blobW(uv, p4, 0.40), bc, bw, sc, sw);
  float sep = (bw - sw) / (bw + sw + 0.0001);
  float m = smoothstep(0.0, EDGE, sep);
  return mix(mix(bc, sc, 0.5), bc, m);
}

vec3 brightPart(vec2 uv, float ph, float aspect) {
  vec3 c = field(uv, ph, aspect);
  float l = dot(c, vec3(0.299, 0.587, 0.114));
  return c * smoothstep(BLOOMT, 1.0, l);
}

vec3 bloom(vec2 uv, float ph, float aspect, float r) {
  vec3 b = vec3(0.0);
  b += brightPart(uv + vec2(r, 0.0), ph, aspect);
  b += brightPart(uv + vec2(-r, 0.0), ph, aspect);
  b += brightPart(uv + vec2(0.0, r), ph, aspect);
  b += brightPart(uv + vec2(0.0, -r), ph, aspect);
  return b / 4.0;
}

float rand(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  float ph = TAU * fract(uTime / T);
  float aspect = uSize.x / uSize.y;

  float u = fract(fc.x / STRIP) - 0.5;
  float wob = sin(fc.y * 0.012 + ph) * WOBBLE;
  float sampleX = fc.x + u * STRENGTH + wob;

  vec2 p = vec2(sampleX, fc.y) / uSize;
  vec2 uv = vec2(p.x * aspect, p.y);

  vec2 w1 = vec2(sin(uv.y * WARPSCALE + ph), cos(uv.x * WARPSCALE + ph));
  vec2 w2 = vec2(sin(uv.y * WARPSCALE * 2.0 + ph * 2.0), cos(uv.x * WARPSCALE * 2.0 + ph * 2.0)) * 0.5;
  uv += (w1 + w2) * WARP;

  float ab = ABERR * (0.3 + abs(u) * 1.4);
  vec3 col = vec3(
    field(uv + vec2(ab, 0.0), ph, aspect).r,
    field(uv, ph, aspect).g,
    field(uv - vec2(ab, 0.0), ph, aspect).b
  );

  float luma = dot(col, vec3(0.299, 0.587, 0.114));
  col = clamp(mix(vec3(luma), col, SAT), 0.0, 1.0);

  float shade = 1.0 - 0.20 * smoothstep(0.12, 0.5, abs(u));
  float hi = 0.14 * exp(-pow((u - 0.18) / 0.10, 2.0));
  float bright = max(col.r, max(col.g, col.b));
  col = col * shade + hi * bright;

  col += bloom(uv, ph, aspect, BLOOMR) * BLOOM;

  vec2 q = fc / uSize - 0.5;
  col *= 1.0 - VIGN * dot(q, q) * 1.8;

  float n = rand(fc) - 0.5;
  col += n * NOISEA;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
