//
//  CADShaders.metal
//  Stratum CNC
//
//  Flat colored lines, solid or dashed, for the 2D CAD canvas. Named apart from the controller's
//  shaders, which share the app's Metal library.
//

#include <metal_stdlib>
using namespace metal;

struct CADUniforms {
    float4x4 modelViewProjectionMatrix;
    float dashLength; // > 0 enables dashing, 0 = solid line
};

struct CADVertexInput {
    float3 position [[attribute(0)]];
    float4 color    [[attribute(1)]];
    float  dist     [[attribute(2)]]; // Distance along the line
};

struct CADVertexOutput {
    float4 position [[position]];
    float4 color;
    float  dist;
};

vertex CADVertexOutput cad_vertex_main(CADVertexInput in [[stage_in]],
                                       constant CADUniforms& uniforms [[buffer(1)]]) {
    CADVertexOutput out;
    out.position = uniforms.modelViewProjectionMatrix * float4(in.position, 1.0);
    out.color = in.color;
    out.dist = in.dist;
    return out;
}

fragment float4 cad_fragment_main(CADVertexOutput in [[stage_in]],
                                  constant CADUniforms& uniforms [[buffer(1)]]) {
    if (uniforms.dashLength > 0.0) {
        float pattern = fmod(in.dist, uniforms.dashLength * 2.0);
        if (pattern > uniforms.dashLength) {
            discard_fragment();
        }
    }
    return in.color;
}
