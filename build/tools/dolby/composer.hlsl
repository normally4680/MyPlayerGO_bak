// From DVPlayer (https://github.com/edi-spack/DVPlayer), MIT, Copyright (c) its authors. Changed: writes P010 planes.
// The Dolby Vision composer of ETSI GS CCM 001 V1.1.1 (clause 5.4) on the GPU, in integers, as CcmComposer.cs
// computes it on the CPU. The base layer (BL) and enhancement layer (EL) are P010 textures read as raw 16-bit codes.
//
//  ElVerticalLuma / ElVerticalChroma   annex B.3, vertical pass of the EL (half the BL's size) to the BL's height
//  ComposeLuma                         per luma sample: polynomial mapping (table) + NLQ residual (table), clause 5.4.3.3
//  ComposeChroma                       per chroma sample: MMR or polynomial mapping + NLQ residual

cbuffer Params : register(b0)
{
    int2 BlSize;        // BL luma samples
    int2 ElSize;        // EL picture (luma samples)
    int HdrBits;
    int BlBits;
    int Residual;       // 1: add the inverse-quantized EL
    int ElRatio;        // 1: the EL has the BL's size, 2: half of it
    int MmrShift;       // 4 + coefficient_log2_denom
    int BlShift;        // 16 - BL_bit_depth: P010 holds the code in its high bits
    int ElShift;
    int Pad0;
    int4 PivotLo;       // pivot_value[cmp][0]
    int4 PivotHi;       // pivot_value[cmp][last]
    int4 Pieces;        // .y .z: pieces of Cb and Cr
    int4 MmrMask;       // .y .z: bit i set when piece i of Cb / Cr is an MMR mapping
    int4 Interior[2][2];// the interior pivots of Cb and Cr: piece = number of them <= s
    int4 Order[2][2];   // MMR order of each piece of Cb and Cr
    float4 Coef[2][8][6];// MMR coefficients of a piece, constant first, times 65536
};

Texture2D<uint> BlY : register(t0);
Texture2D<uint2> BlC : register(t1);
Texture2D<uint> ElY : register(t2);
Texture2D<uint2> ElC : register(t3);
Texture2D<int> Lut : register(t4);        // rows 0-2 polynomial mapping of BL code s; rows 3-5 NLQ of EL code e
Texture2D<uint> ElVY : register(t5);      // vertical pass outputs
Texture2D<uint2> ElVC : register(t6);

RWTexture2D<uint> OutY : register(u0);
RWTexture2D<uint2> OutC : register(u1);
RWTexture2D<uint> ElVYOut : register(u2);
RWTexture2D<uint2> ElVCOut : register(u3);

static const int LutWidth = 2048;

int Clip16(int v) { return clamp(v, 0, 65535); }

// Annex B.3, vertical, luma: output row y of the EL column x (EL rows 0..ElSize.y-1, replicated past the edges).
[numthreads(16, 16, 1)]
void ElVerticalLuma(uint3 id : SV_DispatchThreadID)
{
    int x = id.x, y = id.y;
    if (x >= ElSize.x || y >= BlSize.y) return;
    int last = ElSize.y - 1, n = y >> 1;
    int a = ElY.Load(int3(x, clamp(n - 2, 0, last), 0)) >> ElShift;
    int b = ElY.Load(int3(x, clamp(n - 1, 0, last), 0)) >> ElShift;
    int c = ElY.Load(int3(x, clamp(n, 0, last), 0)) >> ElShift;
    int d = ElY.Load(int3(x, clamp(n + 1, 0, last), 0)) >> ElShift;
    int f = ElY.Load(int3(x, clamp(n + 2, 0, last), 0)) >> ElShift;
    int v = (y & 1) ? ((-9 * b + 111 * c + 29 * d - 3 * f + 64) >> 7)
                    : ((-3 * a + 29 * b + 111 * c - 9 * d + 64) >> 7);
    ElVYOut[int2(x, y)] = Clip16(v);
}

// Annex B.3, vertical, chroma (both components).
[numthreads(16, 16, 1)]
void ElVerticalChroma(uint3 id : SV_DispatchThreadID)
{
    int x = id.x, y = id.y;
    int ecw = (ElSize.x + 1) >> 1, ech = (ElSize.y + 1) >> 1, ch = (BlSize.y + 1) >> 1;
    if (x >= ecw || y >= ch) return;
    int last = ech - 1, n = y >> 1;
    int2 b = (int2)(ElC.Load(int3(x, clamp(n - 1, 0, last), 0)) >> ElShift);
    int2 c = (int2)(ElC.Load(int3(x, clamp(n, 0, last), 0)) >> ElShift);
    int2 d = (int2)(ElC.Load(int3(x, clamp(n + 1, 0, last), 0)) >> ElShift);
    int2 v = (y & 1) ? ((192 * c + 64 * d + 128) >> 8) : ((64 * b + 192 * c + 128) >> 8);
    ElVCOut[int2(x, y)] = uint2(Clip16(v.x), Clip16(v.y));
}

// Annex B.2 / B.3, horizontal: the up-sampled EL at column x of a row of the vertical pass (last: its last column).
int HorizontalY(int x, int y, int last)
{
    int n = x >> 1;
    if ((x & 1) == 0) return ElVY.Load(int3(clamp(n, 0, last), y, 0));
    int s = 22 * (int)ElVY.Load(int3(clamp(n - 3, 0, last), y, 0)) + 94 * (int)ElVY.Load(int3(clamp(n - 2, 0, last), y, 0))
          - 524 * (int)ElVY.Load(int3(clamp(n - 1, 0, last), y, 0)) + 2456 * (int)ElVY.Load(int3(clamp(n, 0, last), y, 0))
          + 2456 * (int)ElVY.Load(int3(clamp(n + 1, 0, last), y, 0)) - 524 * (int)ElVY.Load(int3(clamp(n + 2, 0, last), y, 0))
          + 94 * (int)ElVY.Load(int3(clamp(n + 3, 0, last), y, 0)) + 22 * (int)ElVY.Load(int3(clamp(n + 4, 0, last), y, 0));
    return Clip16((s + 2048) >> 12);
}

int2 HorizontalC(int x, int y, int last)
{
    int n = x >> 1;
    if ((x & 1) == 0) return (int2)ElVC.Load(int3(clamp(n, 0, last), y, 0));
    int2 s = 22 * (int2)ElVC.Load(int3(clamp(n - 3, 0, last), y, 0)) + 94 * (int2)ElVC.Load(int3(clamp(n - 2, 0, last), y, 0))
           - 524 * (int2)ElVC.Load(int3(clamp(n - 1, 0, last), y, 0)) + 2456 * (int2)ElVC.Load(int3(clamp(n, 0, last), y, 0))
           + 2456 * (int2)ElVC.Load(int3(clamp(n + 1, 0, last), y, 0)) - 524 * (int2)ElVC.Load(int3(clamp(n + 2, 0, last), y, 0))
           + 94 * (int2)ElVC.Load(int3(clamp(n + 3, 0, last), y, 0)) + 22 * (int2)ElVC.Load(int3(clamp(n + 4, 0, last), y, 0));
    s = (s + 2048) >> 12;
    return int2(Clip16(s.x), Clip16(s.y));
}

int Nlq(int cmp, int e) { return Lut.Load(int3(clamp(e, 0, LutWidth - 1), 3 + cmp, 0)); }

// Clause 5.4.3.3
uint Output(int v)
{
    int h = (v + (1 << (15 - HdrBits))) >> (16 - HdrBits);
    return (uint)clamp(h, 0, (1 << HdrBits) - 1);
}

[numthreads(16, 16, 1)]
void ComposeLuma(uint3 id : SV_DispatchThreadID)
{
    int x = id.x, y = id.y;
    if (x >= BlSize.x || y >= BlSize.y) return;
    int s = BlY.Load(int3(x, y, 0)) >> BlShift;
    int v = Lut.Load(int3(s, 0, 0));
    if (Residual)
    {
        int e = ElRatio == 2 ? HorizontalY(x, y, ElSize.x - 1) : (int)(ElY.Load(int3(x, y, 0)) >> ElShift);
        v += Nlq(0, e);
    }
    OutY[int2(x, y)] = Output(v) << (16 - HdrBits);
}

// Clause 5.4.2.3.3: sum of C_k tt[k], clamped to 0..0xFFFF. In floats: the result is rounded to HdrBits later, which
// their 24 bits are far finer than, and integers of 64 bits took most of the chroma pass's time.
int Mmr(int ci, int piece, float4 t[6])
{
    int order = Order[ci][piece >> 2][piece & 3];
    float v = dot(t[0], Coef[ci][piece][0]) + dot(t[1], Coef[ci][piece][1]);
    if (order > 1) v += dot(t[2], Coef[ci][piece][2]) + dot(t[3], Coef[ci][piece][3]);
    if (order > 2) v += dot(t[4], Coef[ci][piece][4]) + dot(t[5], Coef[ci][piece][5]);
    return (int)clamp(floor(v), 0, 65535);
}

[numthreads(16, 16, 1)]
void ComposeChroma(uint3 id : SV_DispatchThreadID)
{
    int x = id.x, y = id.y;
    int cw = (BlSize.x + 1) >> 1, ch = (BlSize.y + 1) >> 1;
    if (x >= cw || y >= ch) return;

    // The luma down-sampled to this chroma sample (clause 5.4.2.3.3), edges replicated.
    int xa = clamp(2 * x - 1, 0, BlSize.x - 1), xb = clamp(2 * x, 0, BlSize.x - 1), xc = clamp(2 * x + 1, 0, BlSize.x - 1);
    int r0 = clamp(2 * y, 0, BlSize.y - 1), r1 = clamp(2 * y + 1, 0, BlSize.y - 1);
    int da = ((int)(BlY.Load(int3(xa, r0, 0)) >> BlShift) + 2 * (int)(BlY.Load(int3(xb, r0, 0)) >> BlShift)
            + (int)(BlY.Load(int3(xc, r0, 0)) >> BlShift) + 2) >> 2;
    int db = ((int)(BlY.Load(int3(xa, r1, 0)) >> BlShift) + 2 * (int)(BlY.Load(int3(xb, r1, 0)) >> BlShift)
            + (int)(BlY.Load(int3(xc, r1, 0)) >> BlShift) + 2) >> 2;
    int s0 = (da + db + 1) >> 1;
    int2 sc = (int2)(BlC.Load(int3(x, y, 0)) >> BlShift);

    // The terms: 1, a, b, c, ab, ac, bc, abc, then those squared, then cubed (coefficients of missing orders are 0).
    float3 u = (float3)clamp(int3(s0, sc), PivotLo.xyz, PivotHi.xyz) / (float)(1 << BlBits);
    float4 m = float4(u.x * u.y, u.x * u.z, u.y * u.z, u.x * u.y * u.z), m2 = m * m, m3 = m2 * m;
    float3 u2 = u * u, u3 = u2 * u;
    float4 t[6];
    t[0] = float4(1, u); t[1] = m;
    t[2] = float4(u2, m2.x); t[3] = float4(m2.yzw, 0);
    t[4] = float4(u3, m3.x); t[5] = float4(m3.yzw, 0);

    int2 v;
    [unroll] for (int ci = 0; ci < 2; ci++)
    {
        int s = sc[ci];
        int piece = 0;
        int interior = (ci == 0 ? Pieces.y : Pieces.z) - 1;
        [loop] for (int i = 0; i < interior; i++) piece += s >= Interior[ci][i >> 2][i & 3] ? 1 : 0;
        int mask = ci == 0 ? MmrMask.y : MmrMask.z;
        [branch] if ((mask >> piece) & 1) v[ci] = Mmr(ci, piece, t);
        else v[ci] = Lut.Load(int3(s, 1 + ci, 0));
    }
    if (Residual)
    {
        int2 e = ElRatio == 2 ? HorizontalC(x, y, ((ElSize.x + 1) >> 1) - 1) : (int2)(ElC.Load(int3(x, y, 0)) >> ElShift);
        v += int2(Nlq(1, e.x), Nlq(2, e.y));
    }
    OutC[int2(x, y)] = uint2(Output(v.x), Output(v.y)) << (16 - HdrBits);
}
