// Colocador global con cajas por rama TMR, por recocido simulado.
// Minimiza la longitud de cable (semiperimetro) con un tope de ocupacion por casillero.
// Lo legaliza despues OpenROAD. Uso: place_tmr entrada.txt salida.txt [millones_de_movimientos] [semilla]
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { float x0, y0, x1, y1; } Box;
static uint64_t s = 88172645463325252ull;
static inline uint32_t rnd(void) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return (uint32_t)(s >> 32); }
static inline float uf(void) { return rnd() * (1.0f / 4294967296.0f); }

static int N, M, P;                       // celdas, redes, pines
static float *w, *X, *Y; static int *grp;
static int *ns, *np_c; static float *np_x, *np_y;   // pines por red
static int *cs, *cn;                      // redes por celda
static float *nl; static Box core, box[3];
static int BX, BY; static float bw, bh, *use_, *cap; static float lam;

static float netlen(int n) {
    float a = 1e9, b = -1e9, c = 1e9, d = -1e9;
    for (int k = ns[n]; k < ns[n + 1]; k++) {
        int i = np_c[k]; float x = i < 0 ? np_x[k] : X[i], y = i < 0 ? np_y[k] : Y[i];
        if (x < a) a = x; if (x > b) b = x; if (y < c) c = y; if (y > d) d = y;
    }
    return (b - a) + (d - c);
}
static inline int bin(float x, float y) {
    int i = (int)((x - core.x0) / bw), j = (int)((y - core.y0) / bh);
    if (i < 0) i = 0; if (i >= BX) i = BX - 1; if (j < 0) j = 0; if (j >= BY) j = BY - 1;
    return j * BX + i;
}
static inline float over(int b, float u) { float o = u - cap[b]; return o > 0 ? o * (4.0f + o) * lam / cap[b] : 0; }
static int inside(Box b, float x, float y) { return x >= b.x0 && x <= b.x1 && y >= b.y0 && y <= b.y1; }
static float borde = 0;                   // los flip-flops van mas adentro que el resto, para que no los acerque la legalizacion
static int legal(int g, float x, float y) {
    if (g >= 10) { Box b = box[g - 10]; b.x0 += borde; b.x1 -= borde; return inside(b, x, y); }
    if (g < 3) return inside(box[g], x, y);
    if (!inside(core, x, y)) return 0;
    for (int k = 0; k < 3; k++) if (inside(box[k], x, y)) return 0;
    return 1;
}

int main(int argc, char **argv) {
    if (getenv("TMR_BORDE")) borde = atof(getenv("TMR_BORDE"));   // um; los grupos 10, 11 y 12 son los flip-flops de cada rama
    FILE *f = fopen(argv[1], "r"); double mv = argc > 3 ? atof(argv[3]) : 150; if (argc > 4) s += 7919ull * atoi(argv[4]);
    float util;
    if (fscanf(f, "%d %d %d %f", &N, &M, &P, &util) != 4) return 1;
    if (fscanf(f, "%f %f %f %f", &core.x0, &core.y0, &core.x1, &core.y1) != 4) return 1;
    for (int k = 0; k < 3; k++) if (fscanf(f, "%f %f %f %f", &box[k].x0, &box[k].y0, &box[k].x1, &box[k].y1) != 4) return 1;
    w = malloc(N * 4); X = malloc(N * 4); Y = malloc(N * 4); grp = malloc(N * 4);
    for (int i = 0; i < N; i++) if (fscanf(f, "%f %d", &w[i], &grp[i]) != 2) return 1;
    ns = calloc(M + 1, 4); np_c = malloc(P * 4); np_x = malloc(P * 4); np_y = malloc(P * 4); cs = calloc(N + 2, 4);
    for (int n = 0, k = 0; n < M; n++) {
        int c; if (fscanf(f, "%d", &c) != 1) return 1;
        for (int j = 0; j < c; j++, k++) { if (fscanf(f, "%d %f %f", &np_c[k], &np_x[k], &np_y[k]) != 3) return 1; if (np_c[k] >= 0) cs[np_c[k] + 1]++; }
        ns[n + 1] = k;
    }
    for (int i = 0; i < N; i++) cs[i + 1] += cs[i];
    cn = malloc((cs[N] + 1) * 4); int *t = calloc(N, 4);
    for (int n = 0; n < M; n++) for (int k = ns[n]; k < ns[n + 1]; k++) if (np_c[k] >= 0) { int i = np_c[k]; cn[cs[i] + t[i]++] = n; }
    const float H = 2.72f; bw = 9.2f; bh = 3 * H;
    BX = (int)((core.x1 - core.x0) / bw); BY = (int)((core.y1 - core.y0) / bh); bw = (core.x1 - core.x0) / BX; bh = (core.y1 - core.y0) / BY;
    use_ = calloc(BX * BY, 4); cap = malloc(BX * BY * 4);
    for (int b = 0; b < BX * BY; b++) cap[b] = util * bw * bh;
    for (int i = 0; i < N; i++) {
        Box b = grp[i] < 3 ? box[grp[i]] : grp[i] >= 10 ? box[grp[i] - 10] : core;
        do { X[i] = b.x0 + uf() * (b.x1 - b.x0); Y[i] = b.y0 + uf() * (b.y1 - b.y0); } while (!legal(grp[i], X[i], Y[i]));
        use_[bin(X[i], Y[i])] += w[i] * H;
    }
    nl = malloc(M * 4); double L = 0; for (int n = 0; n < M; n++) L += nl[n] = netlen(n);
    fprintf(stderr, "inicio: %.1f mm\n", L / 1000);
    double total = mv * 1e6; float T = 400, R = core.x1 - core.x0; const int steps = 200; float nn[4096];
    for (int st = 0; st < steps; st++) {
        long acc = 0, cnt = (long)(total / steps); lam = 1.0f + 40.0f * st * st / (steps * steps);
        for (long m = 0; m < cnt; m++) {
            int i = rnd() % N; float ox = X[i], oy = Y[i];
            float x = ox + (2 * uf() - 1) * R, y = oy + (2 * uf() - 1) * R;
            if (!legal(grp[i], x, y)) continue;
            int a = bin(ox, oy), b = bin(x, y); float ar = w[i] * H, d = 0;
            if (a != b) d += over(b, use_[b] + ar) - over(b, use_[b]) + over(a, use_[a] - ar) - over(a, use_[a]);
            X[i] = x; Y[i] = y; int q = 0;
            for (int k = cs[i]; k < cs[i + 1]; k++) { nn[q] = netlen(cn[k]); d += nn[q++] - nl[cn[k]]; }
            if (d <= 0 || uf() < expf(-d / T)) {
                q = 0; for (int k = cs[i]; k < cs[i + 1]; k++) nl[cn[k]] = nn[q++];
                if (a != b) { use_[a] -= ar; use_[b] += ar; }
                acc++;
            } else { X[i] = ox; Y[i] = oy; }
        }
        float r = (float)acc / cnt; T *= r > 0.9f ? 0.5f : r > 0.8f ? 0.85f : r > 0.15f ? 0.96f : 0.9f;
        if (getenv("VERBOSE") && st % 20 == 0) fprintf(stderr, "%d T=%.2f R=%.0f acc=%.2f\n", st, T, R, r);
        R *= 1 - 0.44f + r; if (R > core.x1 - core.x0) R = core.x1 - core.x0; if (R < 6) R = 6;
    }
    L = 0; for (int n = 0; n < M; n++) L += netlen(n);
    float mx = 0; for (int b = 0; b < BX * BY; b++) { float u = use_[b] / (bw * bh); if (u > mx) mx = u; }
    fprintf(stderr, "final: %.1f mm, ocupacion maxima por casillero %.2f (tope %.2f)\n", L / 1000, mx, util);
    f = fopen(argv[2], "w"); for (int i = 0; i < N; i++) fprintf(f, "%.3f %.3f\n", X[i], Y[i]); fclose(f);
    return 0;
}
