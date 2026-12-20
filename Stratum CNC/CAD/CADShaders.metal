//
//  CADShaders.metal
//  Stratum CNC
//
//  Flat colored lines for the 2D CAD canvas. Named apart from the controller's shaders, which
//  share the app's Metal library.
//

#include <metal_stdlib>
using namespace metal;

struct CADUniforms {
    float4x4 modelViewProjectionMatrix;
};

struct CADVertexInput {
    float3 position [[attribute(0)]];
    float4 color    [[attribute(1)]];
};

struct CADVertexOutput {
    float4 position [[position]];
    float4 color;
};

vertex CADVertexOutput cad_vertex_main(CADVertexInput in [[stage_in]],
                                       constant CADUniforms& uniforms [[buffer(1)]]) {
    CADVertexOutput out;
    out.position = uniforms.modelViewProjectionMatrix * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

fragment float4 cad_fragment_main(CADVertexOutput in [[stage_in]]) {
    return in.color;
}
