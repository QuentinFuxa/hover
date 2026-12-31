"""The shader of the app (`octopus.glsl`), with what a film needs: longer arms, a body that turns, keys that come one by one."""
s = open('octopus.glsl').read()
def r(a, b, n=1):
    global s
    assert s.count(a) >= 1, a
    s = s.replace(a, b)
r('uniform float res, zoom, pitchC, pitchS, eyesOn, keysOn, phonesOn;', 'uniform float res, zoom, eyesOn;\nuniform vec4 keysOn; uniform vec2 keyMid; uniform vec4 ball6[6]; uniform mat3 view;\nconst float phonesOn = 0.;')
r('uniform vec3 arm[42];', 'uniform vec3 arm[54];')
r('mat3 V;  ', '#define V view\n//')
r('  V = transpose(mat3(1, 0, 0, 0, pitchC, -pitchS, 0, pitchS, pitchC));\n', '')
r('float limb(vec3 p, int i) {\n  float d = 9.;\n  for (int j = 0; j < 3; j++) {', 'vec2 limb(vec3 p, int i) {\n  vec2 d = vec2(9., 0);\n  for (int j = 0; j < 4; j++) {')
r('i * 7 + 2 * j', 'i * 9 + 2 * j')
r('d = min(d, a.x - mix(RADIUS.x, RADIUS.y, smoothstep(-.1, 1., (float(j) + a.y) / 3.)));', 'float u = (float(j) + a.y) / 4.; a.x -= mix(RADIUS.x, TIP, smoothstep(-.1, 1., u)); if (a.x < d.x) d = vec2(a.x, u);')
r('const vec2 RADIUS = vec2(.2927, .1751)', 'const float TIP = .158; const vec2 RADIUS = vec2(.2927, .1751)')
r('''  for (int i = 0; i < 3; i++) d = smin(d, limb(p, first + i), i == 0 ? max(k, mix(.16, 1., smoothstep(-1.55, -1., p.y))) : k);''',
'''  for (int i = 0; i < 3; i++) {
    vec4 b = ball6[first + i]; float near = length(p - b.xyz) - b.w; if (near > max(d, 0.) + .5) continue;
    vec2 l = limb(p, first + i); float free = smoothstep(.22, .5, l.y);
    float w = i == 0 ? max(k, mix(.16, 1., smoothstep(-1.55, -1., p.y))) : k;
    d = smin(d, l.x, mix(w, min(w, .11), free));
  }''')
# both sides always, for arms that cross the middle
r('  if (p.x > -.4) d = half_(p, body, 0);\n  if (p.x < .4) d = min(d, half_(p, body, 3));', '  d = min(half_(p, body, 0), half_(p, body, 3));')
r('if (keysOn > .02)', 'if (keysOn.x + keysOn.y + keysOn.z + keysOn.w > .02)')
r('V * p - vec3(middle, .30)', 'V * p - vec3(keyMid, .30)')
r('      float at = radians', '      if (keysOn[i] < .02) continue;\n      float at = radians')
r('mix(.6, 1., keysOn), keysOn, keysOn) + .06', 'mix(.3, 1., keysOn[i]), keysOn[i], keysOn[i]) + .06 * min(keysOn[i], 1.)')
r('b.z)), 0.) - .06;', 'b.z)), 0.) - .06 * min(keysOn[i], 1.);')
r('clamp(min(m, e) * .85, .0025, .034)', 'clamp(min(m, e) * .85, .004, .055)')
r('(FAR + LIFT) - middle) / (1.907 * zoom)', '(FAR + LIFT) + vec2(0, .45)) / 1.5')
r('// Ink thinned in the gel.', 'float INK = .5;')
r('q = ink(p), swirl', 'q = INK, swirl')
r('mix(1.22, .74, ink(p))', 'mix(1.22, .74, INK)')
r('float m = -map(q), e = eyes(q);', 'float m = -map(q), e = 9.; if (i % 4 == 0) INK = ink(q);')
r('if (m < 0.) { float s', 'if (m < 0.) { if (i % 6 == 0) INK = ink(q); float s')
SRC = s
