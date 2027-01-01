// Dolby Vision through Windows' own Dolby Vision Extensions, for MyPlayerGO's mpv.
// The enhancement layer is composed by a shader after ETSI GS CCM 001 (composer.hlsl, from DVPlayer, MIT), libdovi (MIT)
// makes the metadata fit the composed picture, Dolby's renderer effect maps it for the display. How the effect is
// driven: docs/host-contract.md of DVLC (https://github.com/eliasailenei/DVLC, LGPL-2.1-or-later).
#define NOMINMAX
#include <windows.h>
#include <appmodel.h>
#include <d3d11_4.h>
#include <d3dcompiler.h>
#include <dxgi1_6.h>
#include <mfapi.h>
#include <mferror.h>
#include <mftransform.h>
#include <activation.h>
#include <wrl/client.h>
#include <algorithm>
#include <cstdarg>
#include <condition_variable>
#include <cstdio>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include "mpg_dolby.h"
#include "composer.inc"
extern "C" {
struct DoviData { const uint8_t *data; size_t len; };
void *dovi_parse_unspec62_nalu(const uint8_t *, size_t);
int32_t dovi_convert_rpu_with_mode(void *, uint8_t);
const DoviData *dovi_write_rpu(void *);
const char *dovi_rpu_get_error(const void *);
void dovi_data_free(const DoviData *);
void dovi_rpu_free(void *);
}
using Microsoft::WRL::ComPtr;

struct Base { ComPtr<ID3D11Device> device; ComPtr<ID3D11DeviceContext> context; };
struct Engine;
static thread_local Engine *cur;
static Base *base();
static void say(const char *, ...);
static bool bad(HRESULT hr, const char *what) { if (SUCCEEDED(hr)) return false; say("%s: 0x%08lx", what, (unsigned long)hr); return true; }
#define dev (base()->device)
#define ctx (base()->context)

struct AVRationalLike { int num, den; };
// theirs: the same texture on the player's device.
struct Tex { ComPtr<ID3D11Texture2D> t, theirs; ComPtr<ID3D11ShaderResourceView> y, c, rgb; ComPtr<ID3D11UnorderedAccessView> uy, uc; ComPtr<ID3D11RenderTargetView> rt; UINT w = 0, h = 0; };
static bool make(Tex &o, UINT w, UINT h, DXGI_FORMAT f, UINT bind, ID3D11Device *share = nullptr) {
    D3D11_TEXTURE2D_DESC d = {}; if (share) d.MiscFlags = D3D11_RESOURCE_MISC_SHARED; d.Width = w; d.Height = h; d.MipLevels = d.ArraySize = 1; d.Format = f; d.SampleDesc.Count = 1; d.BindFlags = bind;
    if (bad(dev->CreateTexture2D(&d, nullptr, &o.t), "texture")) return false;
    if (share) { ComPtr<IDXGIResource> r; HANDLE h; if (bad(o.t.As(&r), "shared texture") || bad(r->GetSharedHandle(&h), "shared handle") || bad(share->OpenSharedResource(h, IID_PPV_ARGS(&o.theirs)), "shared texture in the player")) return false; }
    o.w = w; o.h = h;
    if (f == DXGI_FORMAT_P010) {
        CD3D11_SHADER_RESOURCE_VIEW_DESC a(D3D11_SRV_DIMENSION_TEXTURE2D, DXGI_FORMAT_R16_UINT), b(D3D11_SRV_DIMENSION_TEXTURE2D, DXGI_FORMAT_R16G16_UINT);
        if (bad(dev->CreateShaderResourceView(o.t.Get(), &a, &o.y), "luma view") || bad(dev->CreateShaderResourceView(o.t.Get(), &b, &o.c), "chroma view")) return false;
        if (bind & D3D11_BIND_UNORDERED_ACCESS) {
            D3D11_UNORDERED_ACCESS_VIEW_DESC c = {DXGI_FORMAT_R16_UINT, D3D11_UAV_DIMENSION_TEXTURE2D}, e = {DXGI_FORMAT_R16G16_UINT, D3D11_UAV_DIMENSION_TEXTURE2D};
            if (bad(dev->CreateUnorderedAccessView(o.t.Get(), &c, &o.uy), "luma write") || bad(dev->CreateUnorderedAccessView(o.t.Get(), &e, &o.uc), "chroma write")) return false;
        }
        return true;
    }
    if (bind & D3D11_BIND_SHADER_RESOURCE && bad(dev->CreateShaderResourceView(o.t.Get(), nullptr, &o.rgb), "view")) return false;
    if (bind & D3D11_BIND_RENDER_TARGET && bad(dev->CreateRenderTargetView(o.t.Get(), nullptr, &o.rt), "target")) return false;
    if (bind & D3D11_BIND_UNORDERED_ACCESS && bad(dev->CreateUnorderedAccessView(o.t.Get(), nullptr, &o.uy), "write")) return false;
    return true;
}

static const int LUT = 2048;
struct Composer {
    ComPtr<ID3D11ComputeShader> vy, vc, luma, chroma; ComPtr<ID3D11Buffer> cb; ComPtr<ID3D11Texture2D> lut; ComPtr<ID3D11ShaderResourceView> lutv; Tex ely, elc;
    std::vector<int> par = std::vector<int>(444), tab = std::vector<int>(LUT * 6);
    bool init() {
        auto cs = [&](const char *e, ComPtr<ID3D11ComputeShader> &s) { ComPtr<ID3DBlob> b, m; HRESULT hr = D3DCompile(kComposer, sizeof kComposer - 1, "composer", nullptr, nullptr, e, "cs_5_0", D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &b, &m); if (FAILED(hr)) { say("%s: %s", e, m ? (char *)m->GetBufferPointer() : "?"); return false; } return !bad(dev->CreateComputeShader(b->GetBufferPointer(), b->GetBufferSize(), nullptr, &s), e); };
        if (!cs("ElVerticalLuma", vy) || !cs("ElVerticalChroma", vc) || !cs("ComposeLuma", luma) || !cs("ComposeChroma", chroma)) return false;
        CD3D11_BUFFER_DESC bd(444 * 4, D3D11_BIND_CONSTANT_BUFFER); CD3D11_TEXTURE2D_DESC td(DXGI_FORMAT_R32_SINT, LUT, 6, 1, 1, D3D11_BIND_SHADER_RESOURCE);
        return !bad(dev->CreateBuffer(&bd, nullptr, &cb), "params") && !bad(dev->CreateTexture2D(&td, nullptr, &lut), "tables") && !bad(dev->CreateShaderResourceView(lut.Get(), nullptr, &lutv), "table view");
    }
    static int64_t clampl(int64_t v, int64_t a, int64_t b) { return std::min(std::max(v, a), b); }
    bool run(const mpg_dolby_map *m, Tex &bl, Tex *el, Tex &out) {
        const int den = m->denom, bb = m->bl_bits, eb = m->el_bits, vb = m->vdr_bits; const bool res = el && m->residual;
        std::fill(tab.begin(), tab.end(), 0); std::fill(par.begin(), par.end(), 0);
        for (int c = 0; c < 3; c++) {
            const mpg_dolby_curve &cv = m->curve[c]; const int np = cv.pivots - 1;
            for (int s0 = 0; s0 < 1 << bb; s0++) {
                int i = 0; while (i < np - 1 && s0 >= cv.pivot[i + 1]) i++;
                if (cv.mmr[i]) continue;
                int64_t s = clampl(s0, cv.pivot[0], cv.pivot[np]), ss = 1, v = 0; int sh = 20;
                for (int k = 0; k <= cv.poly_order[i]; k++) { v += cv.poly[i][k] * (ss << sh); ss *= s; sh -= bb; }
                tab[c * LUT + s0] = (int)clampl(std::max<int64_t>(v, 0) >> (4 + den), 0, 0xffff);
            }
            if (res) for (int e = 0; e < LUT; e++) {
                int64_t rr = (int64_t)e - m->nlq_offset[c]; if (!rr) continue;
                int64_t sg = rr < 0 ? -1 : 1; rr = ((rr * 2) - sg) * (1 << (10 - eb));
                int64_t dq = rr * m->nlq_slope[c] + m->nlq_threshold[c] * (1 << (11 - eb)) * sg, R = m->nlq_max[c] * (1 << (11 - eb));
                tab[(3 + c) * LUT + e] = (int)(clampl(dq, -R, R) >> (den - 5 - eb));
            }
        }
        const int ratio = res ? (el->w == bl.w ? 1 : 2) : 0; int *p = par.data();
        p[0] = bl.w; p[1] = bl.h; if (res) { p[2] = el->w; p[3] = el->h; }
        p[4] = vb; p[5] = bb; p[6] = res; p[7] = ratio; p[8] = 4 + den; p[9] = 16 - bb; p[10] = 16 - eb;
        for (int c = 0; c < 3; c++) { p[12 + c] = m->curve[c].pivot[0]; p[16 + c] = m->curve[c].pivot[m->curve[c].pivots - 1]; p[20 + c] = m->curve[c].pivots - 1; }
        for (int ci = 0; ci < 2; ci++) {
            const mpg_dolby_curve &cv = m->curve[1 + ci]; int mask = 0;
            for (int i = 0; i < cv.pivots - 1; i++) {
                if (!cv.mmr[i]) continue;
                mask |= 1 << i; p[44 + 8 * ci + i] = cv.mmr_order[i];
                float *q = (float *)&p[60 + 24 * (ci * 8 + i)]; const float unit = 65536.f / float(1ll << den); q[0] = cv.mmr_constant[i] * unit;
                for (int k = 0; k < 7 * cv.mmr_order[i]; k++) { static const int at[21] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 18, 19, 20, 21, 22}; q[at[k]] = cv.mmr_coef[i][k / 7][k % 7] * unit; }
            }
            p[25 + ci] = mask; for (int i = 1; i < cv.pivots - 1; i++) p[28 + 8 * ci + i - 1] = cv.pivot[i];
        }
        if (ratio == 2 && ely.w != el->w && (!make(ely, el->w, bl.h, DXGI_FORMAT_R16_UINT, 0x88) || !make(elc, (el->w + 1) / 2, (bl.h + 1) / 2, DXGI_FORMAT_R16G16_UINT, 0x88))) return false;
        auto go = [](UINT w, UINT h) { ctx->Dispatch((w + 15) / 16, (h + 15) / 16, 1); };
        ctx->UpdateSubresource(lut.Get(), 0, nullptr, tab.data(), LUT * 4, 0); ctx->UpdateSubresource(cb.Get(), 0, nullptr, par.data(), 0, 0);
        ctx->CSSetConstantBuffers(0, 1, cb.GetAddressOf());
        ID3D11ShaderResourceView *sv[9] = {bl.y.Get(), bl.c.Get(), res ? el->y.Get() : nullptr, res ? el->c.Get() : nullptr, lutv.Get()}, *nos[9] = {}; ID3D11UnorderedAccessView *nou[5] = {};
        ctx->CSSetShaderResources(0, 9, sv);
        if (ratio == 2) {
            ID3D11UnorderedAccessView *u[2] = {ely.uy.Get(), elc.uy.Get()}; ctx->CSSetUnorderedAccessViews(2, 2, u, nullptr);
            ctx->CSSetShader(vy.Get(), nullptr, 0); go(el->w, bl.h); ctx->CSSetShader(vc.Get(), nullptr, 0); go((el->w + 1) / 2, (bl.h + 1) / 2);
            ctx->CSSetUnorderedAccessViews(2, 2, nou, nullptr); ID3D11ShaderResourceView *r[2] = {ely.rgb.Get(), elc.rgb.Get()}; ctx->CSSetShaderResources(5, 2, r);
        }
        ID3D11UnorderedAccessView *o[2] = {out.uy.Get(), nullptr}; ctx->CSSetUnorderedAccessViews(0, 2, o, nullptr); ctx->CSSetShader(luma.Get(), nullptr, 0); go(bl.w, bl.h);
        o[0] = nullptr; o[1] = out.uc.Get(); ctx->CSSetUnorderedAccessViews(0, 2, o, nullptr); ctx->CSSetShader(chroma.Get(), nullptr, 0); go((bl.w + 1) / 2, (bl.h + 1) / 2);
        ctx->CSSetUnorderedAccessViews(0, 5, nou, nullptr); ctx->CSSetShaderResources(0, 9, nos); ctx->CSSetShader(nullptr, nullptr, 0);
        return true;
    }
};

static const GUID kPath = {0x39570660, 0x4f1c, 0x45d8, {0x9b, 0x0d, 0x0e, 0xf6, 0x74, 0x85, 0x3f, 0x3a}}, kProfile = {0x8437d4b9, 0xd448, 0x4fcd, {0x9b, 0x6b, 0x83, 0x9b, 0xf9, 0x6c, 0x77, 0x98}},
    kFourcc = {0xd7be3fe0, 0x2bc7, 0x492d, {0xb8, 0x43, 0x61, 0xa1, 0x91, 0x9b, 0x70, 0xc3}}, kKind = {0x657c3e17, 0x3341, 0x41a7, {0x9a, 0xe6, 0x37, 0xa9, 0xd6, 0x99, 0x85, 0x1f}}, kKindVal = {0x107af0e0, 0xef1a, 0x4d19, {0xab, 0xa8, 0x67, 0xa1, 0x63, 0x07, 0x3d, 0x13}},
    kUnits = {0x424c754c, 0x97c8, 0x48d6, {0x87, 0x77, 0xfc, 0x41, 0xf7, 0xb6, 0x08, 0x79}}, kUnitType = {0x089e57c7, 0x47d3, 0x4a26, {0xbf, 0x9c, 0x4b, 0x64, 0xfa, 0xfb, 0x5d, 0x1e}}, kP010 = {0x30313050, 0, 0x10, {0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71}}, kRGB10 = {0x1f, 0, 0x10, {0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71}},
    kCustomPrim = {0x47537213, 0x8cfb, 0x4722, {0xaa, 0x34, 0xfb, 0xc9, 0xe2, 0x4d, 0x77, 0xb8}}, kMaxMaster = {0xd6c6b997, 0x272f, 0x4ca1, {0x8d, 0, 0x80, 0x42, 0x11, 0x1a, 0x0f, 0xf6}}, kMinMaster = {0x839a4460, 0x4e7e, 0x4b4f, {0xae, 0x79, 0xcc, 0x08, 0x90, 0x5c, 0x7b, 0x27}};
struct Dolby {
    ComPtr<IMFTransform> t; ComPtr<IMFDXGIDeviceManager> mgr; std::wstring path; DXGI_OUTPUT_DESC1 od = {}; bool hdr = true;
    bool load() {
        UINT32 n = 0, len = 0; const wchar_t *fam = L"DolbyLaboratories.DolbyVisionAccess_rz1tebttyb220";
        GetPackagesByPackageFamily(fam, &n, nullptr, &len, nullptr); if (!n) { say("the Dolby Vision Extensions are not installed"); return false; }
        std::vector<PWSTR> names(n); std::vector<WCHAR> buf(len); if (GetPackagesByPackageFamily(fam, &n, names.data(), &len, buf.data())) return false;
        std::wstring dll; PACKAGE_INFO_REFERENCE ref; if (OpenPackageInfoByFullName(names[0], 0, &ref)) return false;
        UINT32 l = 0, k = 0; GetPackageInfo(ref, PACKAGE_FILTER_HEAD | PACKAGE_FILTER_DIRECT, &l, nullptr, &k); std::vector<BYTE> ib(l);
        if (GetPackageInfo(ref, PACKAGE_FILTER_HEAD | PACKAGE_FILTER_DIRECT, &l, ib.data(), &k)) return false;
        for (UINT32 i = 0; i < k; i++) { std::wstring p = ((PACKAGE_INFO *)ib.data())[i].path; AddDllDirectory(p.c_str()); std::wstring c = p + L"\\x64\\DolbyVisionPlugin.dll"; if (GetFileAttributesW(c.c_str()) != INVALID_FILE_ATTRIBUTES) { dll = c; AddDllDirectory((p + L"\\x64").c_str()); } }
        ClosePackageInfo(ref);
        HMODULE m = LoadLibraryExW(dll.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_USER_DIRS | LOAD_LIBRARY_SEARCH_SYSTEM32); if (!m) { say("the extension doesn't load: %lu", GetLastError()); return false; }
        auto cs = (HRESULT(WINAPI *)(PCNZWCH, UINT32, HSTRING *))GetProcAddress(LoadLibraryW(L"combase.dll"), "WindowsCreateString"); auto gf = (HRESULT(WINAPI *)(HSTRING, IActivationFactory **))GetProcAddress(m, "DllGetActivationFactory");
        const wchar_t *cls = L"DolbyVisionPlugin.RendererEffect"; HSTRING hs; cs(cls, (UINT32)wcslen(cls), &hs); ComPtr<IActivationFactory> f; ComPtr<IInspectable> o;
        return !bad(gf(hs, &f), "effect factory") && !bad(f->ActivateInstance(&o), "effect") && !bad(o.As(&t), "effect as a transform");
    }
    static BOOL CALLBACK named(HMONITOR m, HDC, LPRECT, LPARAM p) { auto *a = (std::pair<std::wstring, HMONITOR> *)p; MONITORINFOEXW i = {}; i.cbSize = sizeof i; if (GetMonitorInfoW(m, &i) && a->first == i.szDevice) a->second = m; return TRUE; }
    bool display(const char *name) {
        POINT o0 = {0, 0}; HMONITOR mon = MonitorFromPoint(o0, MONITOR_DEFAULTTOPRIMARY); if (name && *name) { std::pair<std::wstring, HMONITOR> a(std::wstring(name, name + strlen(name)), nullptr); EnumDisplayMonitors(nullptr, nullptr, named, (LPARAM)&a); if (a.second) mon = a.second; } MONITORINFOEXW mi = {}; mi.cbSize = sizeof mi; GetMonitorInfoW(mon, &mi);
        UINT32 np, nm; GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &np, &nm); std::vector<DISPLAYCONFIG_PATH_INFO> ps(np); std::vector<DISPLAYCONFIG_MODE_INFO> ms(nm); QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &np, ps.data(), &nm, ms.data(), nullptr);
        for (auto &p : ps) {
            DISPLAYCONFIG_SOURCE_DEVICE_NAME s = {}; s.header = {DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME, sizeof s, p.sourceInfo.adapterId, p.sourceInfo.id}; if (DisplayConfigGetDeviceInfo(&s.header) || wcscmp(s.viewGdiDeviceName, mi.szDevice)) continue;
            DISPLAYCONFIG_TARGET_DEVICE_NAME t = {}; t.header = {DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME, sizeof t, p.targetInfo.adapterId, p.targetInfo.id}; if (!DisplayConfigGetDeviceInfo(&t.header)) path = t.monitorDevicePath;
        }
        ComPtr<IDXGIDevice> dd; dev.As(&dd); ComPtr<IDXGIAdapter> ad; dd->GetAdapter(&ad); ComPtr<IDXGIOutput> o;
        for (UINT i = 0; ad->EnumOutputs(i, &o) == S_OK; i++) { ComPtr<IDXGIOutput6> o6; DXGI_OUTPUT_DESC1 d; if (SUCCEEDED(o.As(&o6)) && SUCCEEDED(o6->GetDesc1(&d)) && d.Monitor == mon) od = d; }
        say("display %ls, peak %.0f nits, %s", path.c_str(), od.MaxLuminance, od.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020 ? "HDR on" : "HDR off"); hdr = od.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020; return hdr && !path.empty();
    }
    bool setup(UINT w, UINT h, AVRationalLike fps, const wchar_t *profile) {
        UINT tok; ComPtr<IMFAttributes> a; if (bad(MFCreateDXGIDeviceManager(&tok, &mgr), "device manager") || bad(mgr->ResetDevice(dev.Get(), tok), "reset") || bad(t->GetAttributes(&a), "attributes")) return false;
        a->SetString(kPath, path.c_str()); Sleep(250);
        auto area = [&](IMFMediaType *m) { MFVideoArea v = {}; v.Area.cx = w; v.Area.cy = h; for (auto g : {&MF_MT_GEOMETRIC_APERTURE, &MF_MT_PAN_SCAN_APERTURE, &MF_MT_MINIMUM_DISPLAY_APERTURE}) m->SetBlob(*g, (UINT8 *)&v, sizeof v); };
        ComPtr<IMFMediaType> i, o; MFCreateMediaType(&i); MFCreateMediaType(&o);
        i->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video); i->SetGUID(MF_MT_SUBTYPE, kP010); MFSetAttributeSize(i.Get(), MF_MT_FRAME_SIZE, w, h); i->SetUINT32(MF_MT_DEFAULT_STRIDE, w * 2); i->SetGUID(kKind, kKindVal); i->SetUINT32(MF_MT_VIDEO_CHROMA_SITING, 6); area(i.Get());
        i->SetString(kProfile, profile); { UINT v[4] = {15, 9, 2, 99}; if (wcscmp(profile, L"dvhe.05") == 0) { v[0] = v[1] = 99; v[2] = 1; }
          if (v[0] != 99) i->SetUINT32(MF_MT_TRANSFER_FUNCTION, v[0]); if (v[1] != 99) i->SetUINT32(MF_MT_VIDEO_PRIMARIES, v[1]); if (v[2] != 99) i->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, v[2]); if (v[3] != 99) i->SetUINT32(MF_MT_YUV_MATRIX, v[3]); } i->SetUINT32(MF_MT_VIDEO_ROTATION, 0); i->SetUINT32(MF_MT_FIXED_SIZE_SAMPLES, 1); i->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, 1);
        MFSetAttributeRatio(i.Get(), MF_MT_FRAME_RATE, fps.num, fps.den); MFSetAttributeRatio(i.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1); i->SetUINT32(kFourcc, 0x43564548); i->SetUINT32(MF_MT_SAMPLE_SIZE, w * h * 3); i->SetUINT32(MF_MT_INTERLACE_MODE, 2);
        if (bad(t->SetInputType(0, i.Get(), 0), "input type") || bad(t->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, (ULONG_PTR)mgr.Get()), "D3D manager") || bad(t->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0), "begin")) return false;
        float pr[8] = {od.RedPrimary[0], od.RedPrimary[1], od.GreenPrimary[0], od.GreenPrimary[1], od.BluePrimary[0], od.BluePrimary[1], od.WhitePoint[0], od.WhitePoint[1]};
        o->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video); o->SetGUID(MF_MT_SUBTYPE, kRGB10); MFSetAttributeSize(o.Get(), MF_MT_FRAME_SIZE, w, h); o->SetUINT32(MF_MT_YUV_MATRIX, 0); o->SetBlob(kCustomPrim, (UINT8 *)pr, sizeof pr); o->SetUINT32(MF_MT_VIDEO_LIGHTING, 2); o->SetUINT32(MF_MT_TRANSFER_FUNCTION, 15); o->SetUINT32(MF_MT_VIDEO_PRIMARIES, 9);
        o->SetUINT32(MF_MT_DEFAULT_STRIDE, w * 4); o->SetUINT32(MF_MT_VIDEO_CHROMA_SITING, 1); area(o.Get()); o->SetUINT32(kMinMaster, 0); o->SetUINT32(kMaxMaster, od.MaxLuminance > 1 ? (UINT32)od.MaxLuminance : 1000); o->SetUINT32(MF_MT_FIXED_SIZE_SAMPLES, 1); o->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, 1); o->SetUINT32(MF_MT_VIDEO_ROTATION, 0);
        MFSetAttributeRatio(o.Get(), MF_MT_FRAME_RATE, 60, 1); MFSetAttributeRatio(o.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1); o->SetUINT32(MF_MT_ALL_SAMPLES_INDEPENDENT, 1); o->SetUINT32(MF_MT_SAMPLE_SIZE, w * h * 4); o->SetUINT32(MF_MT_INTERLACE_MODE, 2);
        return !bad(t->SetOutputType(0, o.Get(), 0), "output type");
    }
    bool frame(Tex &in, const std::vector<uint8_t> &rpu, LONGLONG at, Tex &out) {
        ComPtr<IMFSample> s, u, r; ComPtr<IMFMediaBuffer> b, ub, rb; ComPtr<IMFCollection> c; BYTE *p;
        MFCreateSample(&s); if (bad(MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D), in.t.Get(), 0, FALSE, &b), "input buffer")) return false; s->AddBuffer(b.Get()); s->SetSampleTime(at); s->SetSampleDuration(417083);
        MFCreateMemoryBuffer((DWORD)rpu.size(), &ub); ub->Lock(&p, nullptr, nullptr); memcpy(p, rpu.data(), rpu.size()); ub->Unlock(); ub->SetCurrentLength((DWORD)rpu.size());
        MFCreateSample(&u); u->AddBuffer(ub.Get()); u->SetSampleTime(at); u->SetSampleDuration(0); u->SetUINT32(kUnitType, 0); MFCreateCollection(&c); c->AddElement(u.Get()); s->SetUnknown(kUnits, c.Get());
        if (bad(t->ProcessInput(0, s.Get(), 0), "ProcessInput")) return false;
        MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D), out.t.Get(), 0, FALSE, &rb); MFCreateSample(&r); r->AddBuffer(rb.Get()); MFT_OUTPUT_DATA_BUFFER o = {}; o.pSample = r.Get(); DWORD st;
        HRESULT hr = t->ProcessOutput(0, 1, &o, &st); if (o.pEvents) o.pEvents->Release(); return !bad(hr, "ProcessOutput");
    }
};


static std::vector<uint8_t> fitRpu(const uint8_t *d, size_t n, bool convert) {
    std::vector<uint8_t> nal = {0x7c, 0x01}, res; if (n > 2 && d[0] == 0x7c) nal.clear(); nal.insert(nal.end(), d, d + n);
    void *r = dovi_parse_unspec62_nalu(nal.data(), nal.size()); const char *e = r ? dovi_rpu_get_error(r) : "no RPU";
    if (e) { say("RPU: %s", e); if (r) dovi_rpu_free(r); return res; }
    if (convert && dovi_convert_rpu_with_mode(r, 2)) say("RPU isn't converted: %s", dovi_rpu_get_error(r));
    if (const DoviData *w = dovi_write_rpu(r)) { res = {0x7c, 0x01}; res.insert(res.end(), w->data, w->data + w->len); dovi_data_free(w); }
    dovi_rpu_free(r); return res;
}

// Dolby's effect draws once a frame and then asks for its event query tens of thousands of times until the graphics
// card is through: a processor core burnt for nothing. On our own context that question sleeps instead: a fence behind
// everything handed over so far wakes it. Only this one object gets the changed table, the player's isn't touched.
struct Patient {
    static const int kGetData = 29; typedef HRESULT(STDMETHODCALLTYPE *Ask)(ID3D11DeviceContext *, ID3D11Asynchronous *, void *, UINT, UINT);
    std::vector<void *> table; void **was = nullptr; Ask ask = nullptr; ID3D11DeviceContext *on = nullptr; ComPtr<ID3D11DeviceContext4> c4; ComPtr<ID3D11Fence> fence; UINT64 n = 0; HANDLE ev = nullptr;
    static thread_local Patient *mine;
    static HRESULT STDMETHODCALLTYPE sleepy(ID3D11DeviceContext *c, ID3D11Asynchronous *q, void *d, UINT size, UINT flags) {
        Patient *p = mine; if (!p) return ((Ask)(*(Patient **)((*(void ***)c) - 1))->ask)(c, q, d, size, flags);
        HRESULT hr = p->ask(c, q, d, size, flags); if (hr != S_FALSE) return hr;
        if (SUCCEEDED(p->c4->Signal(p->fence.Get(), ++p->n)) && SUCCEEDED(p->fence->SetEventOnCompletion(p->n, p->ev))) { p->c4->Flush(); WaitForSingleObject(p->ev, 100); }
        return p->ask(c, q, d, size, flags);
    }
    // On the thread that uses the effect. Direct3D may have put its own table back: looked at every frame.
    void in(ID3D11Device *dv, ID3D11DeviceContext *c) {
        mine = this; void **now = *(void ***)c; if (!table.empty() && now == table.data() + 1) return;
        if (!ev) { ComPtr<ID3D11Device5> d5; if (FAILED(dv->QueryInterface(IID_PPV_ARGS(&d5))) || FAILED(d5->CreateFence(0, D3D11_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence))) || FAILED(c->QueryInterface(IID_PPV_ARGS(&c4)))) return; ev = CreateEventW(nullptr, FALSE, FALSE, nullptr); }
        MEMORY_BASIC_INFORMATION m; if (!VirtualQuery(now, &m, sizeof m)) return; size_t left = ((BYTE *)m.BaseAddress + m.RegionSize - (BYTE *)now) / sizeof(void *);
        table.assign(1, this); table.insert(table.end(), now, now + std::min<size_t>(left, 512)); was = now; ask = (Ask)now[kGetData]; table[1 + kGetData] = (void *)sleepy; on = c; *(void ***)c = table.data() + 1;
    }
    void out() { if (on && !table.empty() && *(void ***)on == table.data() + 1) *(void ***)on = was; on = nullptr; }
    ~Patient() { if (ev) CloseHandle(ev); }
};
thread_local Patient *Patient::mine = nullptr;

// A device of our own: Dolby's effect waits for the graphics card inside ProcessOutput, and the player's renderer must
// not wait with it. Textures are shared, fences keep the order: [n] the player has copied frame n in, [n] ours is out.
struct Engine : Base {
    ComPtr<ID3D11Device> pdev; ComPtr<ID3D11DeviceContext4> pctx, octx; ComPtr<ID3D11Multithread> pmt; ComPtr<ID3D11Fence> inA, inB, outA, outB; UINT64 n = 0;
    mpg_dolby_params p; Composer comp; Patient patient; Dolby dolby; Tex in; bool composes = false;
    // A thread of its own, so the player goes on decoding and drawing meanwhile.
    struct Job { Tex bl, el, out; mpg_dolby_map map; std::vector<uint8_t> rpu; bool hasEl = false, ok = false; int64_t time = 0; UINT64 n = 0; ID3D11Texture2D *to = nullptr; int slice = 0; } jobs[2];
    std::mutex m; std::condition_variable cv; UINT64 done = 0, given = 0; bool quit = false; std::thread worker;
    bool fence(ComPtr<ID3D11Fence> &ours, ComPtr<ID3D11Fence> &theirs) {
        ComPtr<ID3D11Device5> a, b; HANDLE h; if (bad(device.As(&a), "fences") || bad(pdev.As(&b), "the player's fences") || bad(a->CreateFence(0, D3D11_FENCE_FLAG_SHARED, IID_PPV_ARGS(&ours)), "fence") || bad(ours->CreateSharedHandle(nullptr, GENERIC_ALL, nullptr, &h), "fence handle")) return false;
        HRESULT hr = b->OpenSharedFence(h, IID_PPV_ARGS(&theirs)); CloseHandle(h); return !bad(hr, "fence in the player");
    }
    bool slot(Job &j) { return make(j.bl, p.w, p.h, DXGI_FORMAT_P010, D3D11_BIND_SHADER_RESOURCE, pdev.Get()) && make(j.out, p.w, p.h, DXGI_FORMAT_R10G10B10A2_UNORM, D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE, pdev.Get()); }
    bool start() {
        ComPtr<ID3D11DeviceContext> c; ComPtr<IDXGIDevice> dd; ComPtr<IDXGIAdapter> ad; pdev = (ID3D11Device *)p.device; pdev->GetImmediateContext(&c); D3D_FEATURE_LEVEL fl = D3D_FEATURE_LEVEL_11_1;
        if (bad(c.As(&pctx), "the player's context") || bad(c.As(&pmt), "the player's threads") || bad(pdev.As(&dd), "device") || bad(dd->GetAdapter(&ad), "adapter")) return false;
        pmt->SetMultithreadProtected(TRUE);
        if (bad(D3D11CreateDevice(ad.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT, &fl, 1, D3D11_SDK_VERSION, &device, nullptr, &context), "own device")) return false;
        ComPtr<ID3D11Multithread> mt; if (bad(context.As(&octx), "own context") || bad(context.As(&mt), "threads")) return false; mt->SetMultithreadProtected(TRUE);
        AVRationalLike fps = {p.fps_num, p.fps_den}; composes = p.profile == 7;
        if (!dolby.display(p.display)) return false;
        return fence(inA, inB) && fence(outA, outB) && slot(jobs[0]) && slot(jobs[1])
            && (!composes || (make(in, p.w, p.h, DXGI_FORMAT_P010, D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_UNORDERED_ACCESS) && comp.init()))
            && dolby.load() && dolby.setup(p.w, p.h, fps, p.profile == 5 ? L"dvhe.05" : L"dvhe.08");
    }
    void take(void *t, int slice, Tex &to) { D3D11_BOX b = {0, 0, 0, to.w, to.h, 1}; pctx->CopySubresourceRegion(to.theirs.Get(), 0, 0, 0, 0, (ID3D11Texture2D *)t, slice, &b); }
    bool frame(const mpg_dolby_frame *f) {
        if (n - given >= 2) return false;
        Job &j = jobs[(n + 1) % 2]; j.rpu = fitRpu(f->rpu, f->rpu_size, composes); if (j.rpu.empty()) return false;
        j.hasEl = composes && f->el; if (j.hasEl && ((int)j.el.w != f->el_w || (int)j.el.h != f->el_h)) { j.el = Tex(); if (!make(j.el, f->el_w, f->el_h, DXGI_FORMAT_P010, D3D11_BIND_SHADER_RESOURCE, pdev.Get())) return false; }
        j.n = n + 1; j.map = *f->map; j.time = f->time; j.to = (ID3D11Texture2D *)f->out; j.slice = f->out_slice; j.ok = false;
        { pmt->Enter(); take(f->bl, f->bl_slice, j.bl); if (j.hasEl) take(f->el, f->el_slice, j.el); pctx->Signal(inB.Get(), j.n); pctx->Flush(); pmt->Leave(); }
        { std::lock_guard<std::mutex> l(m); n = j.n; } cv.notify_all(); return true;
    }
    bool wait() {
        if (given == n) return false;
        { std::unique_lock<std::mutex> l(m); cv.wait(l, [&] { return done > given; }); } Job &j = jobs[++given % 2]; if (!j.ok) return false;
        pmt->Enter(); pctx->Wait(outB.Get(), j.n); D3D11_BOX b = {0, 0, 0, j.out.w, j.out.h, 1}; pctx->CopySubresourceRegion(j.to, j.slice, 0, 0, 0, j.out.theirs.Get(), 0, &b); pmt->Leave(); return true;
    }
    void work() {
        cur = this; CoInitializeEx(nullptr, COINIT_MULTITHREADED); SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
        for (;;) {
            { std::unique_lock<std::mutex> l(m); cv.wait(l, [&] { return quit || n > done; }); if (quit) break; }
            Job &j = jobs[(done + 1) % 2]; octx->Wait(inA.Get(), j.n); Tex *src = &j.bl; bool ok = true;
            if (composes) { ok = comp.run(&j.map, j.bl, j.hasEl ? &j.el : nullptr, in); src = &in; }
            patient.in(device.Get(), context.Get()); ok = ok && dolby.frame(*src, j.rpu, j.time, j.out); octx->Signal(outA.Get(), j.n); octx->Flush(); j.ok = ok;
            { std::lock_guard<std::mutex> l(m); done = j.n; } cv.notify_all();
        }
        CoUninitialize();
    }
    ~Engine() { if (worker.joinable()) { { std::lock_guard<std::mutex> l(m); quit = true; } cv.notify_all(); worker.join(); } patient.out(); if (dolby.t) { dolby.t->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0); dolby.t->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, 0); } }
};
static Base *base() { return cur; }
static void say(const char *f, ...) { va_list a; va_start(a, f); char b[1024]; vsnprintf(b, sizeof b, f, a); va_end(a); if (cur && cur->p.log) cur->p.log(cur->p.log_ctx, 1, b); }

extern "C" __declspec(dllexport) void mpg_dolby_close(void *h) { cur = (Engine *)h; delete cur; cur = nullptr; }

extern "C" __declspec(dllexport) void *mpg_dolby_open(const mpg_dolby_params *p, float *peak) {
    if (p->abi != MPG_DOLBY_ABI) return nullptr;
    CoInitializeEx(nullptr, COINIT_MULTITHREADED); MFStartup(MF_VERSION, MFSTARTUP_FULL);
    Engine *e = cur = new Engine; e->p = *p; if (!e->start()) { if (peak) *peak = e->dolby.hdr ? 0 : -1; mpg_dolby_close(e); return nullptr; } e->worker = std::thread(&Engine::work, e);
    if (peak) *peak = e->dolby.od.MaxLuminance; cur = nullptr; return e;
}

extern "C" __declspec(dllexport) int mpg_dolby_frame(void *h, const struct mpg_dolby_frame *f) {
    cur = (Engine *)h; bool ok = cur->frame(f); cur = nullptr; return ok;
}
extern "C" __declspec(dllexport) int mpg_dolby_wait(void *h) { cur = (Engine *)h; bool ok = cur->wait(); cur = nullptr; return ok; }
BOOL WINAPI DllMain(HINSTANCE, DWORD, LPVOID) { return TRUE; }
