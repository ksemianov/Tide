#include <metal_stdlib>
using namespace metal;

struct Region {
    uint2 origin, extent;
    uint stride, maskStride, coarsest, pass;
};
using Image = texture2d<half>;
using Target = texture2d<half, access::write>;

inline int2 limit(Image image) {
    return int2(image.get_width(), image.get_height()) - 1;
}

// A reduced pixel is known only if every contributing pixel is known.
kernel void reducePhoto(device const uchar4 *pixels [[buffer(0)]], device const uchar *mask [[buffer(1)]],
                        constant Region &r [[buffer(3)]], Target out [[texture(0)]],
                        uint2 p [[thread_position_in_grid]]) {
    half3 sum = 0;
    bool hole = false;
    for (uint j=0; j<2; ++j) for (uint i=0; i<2; ++i) {
        uint2 q = r.origin + min(2*p + uint2(i,j), r.extent-1);
        sum += half3(pixels[q.y*r.stride+q.x].xyz);
        hole |= mask[q.y*r.maskStride+q.x] != 0;
    }
    out.write(half4(sum / 1020.h, hole ? 0.h : 1.h),p);
}

kernel void reduceLevel(Image raw [[texture(0)]], Target out [[texture(1)]],
                        uint2 p [[thread_position_in_grid]]) {
    half3 sum = 0;
    half known = 1;
    for (uint j=0; j<2; ++j) for (uint i=0; i<2; ++i) {
        half4 c = raw.read(min(2*p + uint2(i,j), uint2(limit(raw))));
        sum += c.xyz;
        known = min(known,c.w);
    }
    out.write(half4(sum * .25h, known),p);
}

constexpr sampler linearPixel(coord::pixel, address::clamp_to_edge, filter::linear);

// Alpha distinguishes the hole, its narrow rim, and valid source patch centers.
kernel void initializeFill(Image raw [[texture(0)]], Image field [[texture(1)]],
                           Target out [[texture(2)]], constant Region &r [[buffer(3)]],
                           uint2 p [[thread_position_in_grid]]) {
    half4 c = raw.read(p);
    if (c.w > 0) {
        half v = 1;
        for (int j=-1;j<=1;++j) for (int i=-1;i<=1;++i)
            v = min(v,raw.sample(linearPixel,float2(p)+.5+1.5*float2(i,j)).w);
        c.w = v < 1.h ? .5h : 1.h;
    } else {
        int2 end = limit(raw);
        c.xyz = 0;
        if (r.coarsest) {
            // Initialize the coarsest hole from its boundary. Prefer the same scanline.
            half total = 0;
            for (int k=0;k<4;++k) {
                int2 step = k<2 ? int2(2*k-1,0) : int2(0,2*k-5);
                for (int d=1;d<=64;++d) {
                    int2 q = int2(p)+step*d;
                    if (any(q<0) || any(q>end)) break;
                    half4 s = raw.read(uint2(q));
                    if (s.w == 0) continue;
                    half weight = (k<2 ? 1.h : .25h) / half(d);
                    c.xyz += weight*s.xyz;
                    total += weight;
                    break;
                }
            }
            c.xyz /= max(.001h,total);
        } else {
            half4 f = field.read(p/2);
            int2 q = clamp(int2(p)+2*int2(f.xy),int2(0),end);
            if (f.w > 0) c.xyz = raw.read(uint2(q)).xyz;
        }
    }
    out.write(c,p);
}

inline uint randomBits(thread uint &seed) {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return seed;
}

// Compare nine filtered samples over a 5x5 patch. Known samples have more weight.
inline void consider(Image fill, int2 p, int2 shift, thread half4 &best) {
    // Check exactly the offset that the half-precision field will store.
    shift = int2(half2(shift));
    int2 q = p+shift;
    if (any(q<2) || any(q>limit(fill)-2) || all(shift==int2(best.xy))) return;
    if (fill.read(uint2(q)).w < 1.h) return;
    half cost = 0;
    for (int j=-1;j<=1;++j) for (int i=-1;i<=1;++i) {
        float2 delta = .5+1.5*float2(i,j);
        half4 a = fill.sample(linearPixel,float2(p)+delta);
        half3 diff = a.xyz - fill.sample(linearPixel,float2(q)+delta).xyz;
        cost += dot(diff,diff) * (.14h + min(1.h,a.w*2.h));
    }
    if (cost < best.z) best = half4(half2(shift),cost,1.h);
}

// Jacobi PatchMatch. Each dispatch reads the previous field and writes a different one.
kernel void search(Image fill [[texture(0)]], Image field [[texture(1)]], Target next [[texture(2)]],
                   constant Region &r [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
    if (fill.read(id).w == 1.h) { next.write(half4(0),id); return; }
    int2 p = int2(id);
    uint seed = id.x*747796405u + id.y*2891336453u + r.pass*234521u + 12345;
    half4 best = half4(0,0,100,0);
    if (!r.coarsest || r.pass>0) {
        int scale = r.pass==0 ? 2 : 1;
        int jump = r.pass==1 ? 4 : r.pass==2 ? 2 : 1;
        for (int k=0;k<5;++k) {
            int2 step = k==4 ? int2(0) : k<2 ? int2(2*k-1,0) : int2(0,2*k-5);
            int2 v = clamp(p/scale + jump*step,int2(0),limit(field));
            half4 f = field.read(uint2(v));
            if (f.w>0) consider(fill,p,int2(f.xy)*scale,best);
        }
    }
    if (best.w==0) {
        for (int d=3;d<=96;d=d*3/2+1) {
            consider(fill,p,int2(d,0),best);
            consider(fill,p,int2(-d,0),best);
            consider(fill,p,int2(0,d),best);
            consider(fill,p,int2(0,-d),best);
        }
    }
    for (int radius=r.coarsest ? 32 : 4; radius>=1; radius/=2) {
        uint bits = randomBits(seed);
        int2 jitter = int2(bits & 65535,bits>>16)*(radius*2+1)/65536-radius;
        consider(fill,p,int2(best.xy)+jitter,best);
    }
    next.write(best,id);
}

inline half confidence(half4 f) {
    return f.w / (.003h + f.z);
}

// Reconstruct missing colors by weighted votes from overlapping source patches.
kernel void vote(Image raw [[texture(0)]], Image field [[texture(1)]], Target fill [[texture(2)]],
                 uint2 id [[thread_position_in_grid]]) {
    if (raw.read(id).w != 0) return;
    half3 sum = 0;
    half total = 0;
    for (int j=-2;j<=2;++j) for (int i=-2;i<=2;++i) {
        int2 q = clamp(int2(id)+int2(i,j),int2(0),limit(raw));
        half4 f = field.read(uint2(q));
        half weight = confidence(f);
        sum += raw.read(uint2(int2(id)+int2(f.xy))).xyz * weight;
        total += weight;
    }
    fill.write(half4(sum/max(total,.0001h),0),id);
}

// Each valid offset maps to known pixels only. These threads never write a donor pixel.
kernel void compose(device uchar4 *pixels [[buffer(0)]], device const uchar *mask [[buffer(1)]],
                    device atomic_uint *failed [[buffer(2)]], constant Region &r [[buffer(3)]],
                    Image field [[texture(0)]], uint2 p [[thread_position_in_grid]]) {
    uint2 pos = r.origin+p;
    if (!mask[pos.y*r.maskStride+pos.x]) return;
    half3 sum = 0;
    half total = 0;
    int2 center = int2(p/2);
    for (int j=-1;j<=1;++j) for (int i=-1;i<=1;++i) {
        half4 f = field.read(uint2(clamp(center+int2(i,j),int2(0),limit(field))));
        if (f.w==0) continue;
        int2 q = int2(pos)+2*int2(f.xy);
        if (any(q < int2(r.origin)) || any(q >= int2(r.origin+r.extent))) continue;
        if (mask[q.y*r.maskStride+q.x]) continue;
        half weight = confidence(f) * (i==0 && j==0 ? 3.h : 1.h);
        sum += half3(pixels[q.y*r.stride+q.x].xyz) * (weight / 255.h);
        total += weight;
    }
    if (total==0) { atomic_store_explicit(failed,1,memory_order_relaxed); return; }
    pixels[pos.y*r.stride+pos.x] = uchar4(uchar3(round(clamp(sum/total,0.h,1.h)*255.h)),255);
}
