import SwiftUI
import MetalKit
import simd

struct MetalPointVertex {
    var position: SIMD3<Float>
    var colorConf: SIMD4<UInt8> // r, g, b, confidence
}

struct PointUniforms {
    var mvp: simd_float4x4
    var pointSize: Float
    var yMin: Float
    var yMax: Float
    var colorMode: Float
}

struct MetalPointCloudView: UIViewRepresentable {
    var points: [PointCloudPoint]
    var pointSize: Float = 14.0
    var yMin: Float = -5.0
    var yMax: Float = 5.0
    var colorMode: Int = 0 // 0 RGB, 1 Elevation, 2 Confidence

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = MTLCreateSystemDefaultDevice()
        mtkView.clearColor = MTLClearColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
        mtkView.depthStencilPixelFormat = .depth32Float
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.preferredFramesPerSecond = 120
        mtkView.delegate = context.coordinator

        context.coordinator.setup(view: mtkView)
        context.coordinator.updatePoints(points)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        mtkView.addGestureRecognizer(pan)

        let twoFingerPan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTranslate(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        mtkView.addGestureRecognizer(twoFingerPan)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        mtkView.addGestureRecognizer(pinch)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleReset))
        doubleTap.numberOfTapsRequired = 2
        mtkView.addGestureRecognizer(doubleTap)

        return mtkView
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        let coord = context.coordinator
        coord.pointSize = pointSize
        coord.yMin = yMin
        coord.yMax = yMax
        coord.colorMode = Float(colorMode)
        if coord.lastPointCount != points.count {
            coord.updatePoints(points)
        }
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private var depthState: MTLDepthStencilState?
        private var vertexBuffer: MTLBuffer?
        private var vertexCount: Int = 0
        var lastPointCount: Int = -1

        var pointSize: Float = 14.0
        var yMin: Float = -5.0
        var yMax: Float = 5.0
        var colorMode: Float = 0

        // Orbit camera state
        private var yaw: Float = 0.65
        private var pitch: Float = 0.42
        private var distance: Float = 4.6
        private var target: SIMD3<Float> = .zero

        func setup(view: MTKView) {
            guard let dev = view.device else { return }
            device = dev
            commandQueue = dev.makeCommandQueue()

            let shaderSource = """
            #include <metal_stdlib>
            using namespace metal;

            struct PointVertexIn {
                float3 position [[attribute(0)]];
                uchar4 colorConf [[attribute(1)]];
            };

            struct PointUniforms {
                float4x4 mvp;
                float pointSize;
                float yMin;
                float yMax;
                float colorMode;
            };

            struct PointVertexOut {
                float4 position [[position]];
                float pointSize [[point_size]];
                float4 color;
                float discarded;
            };

            static float3 turboRamp(float t) {
                float x = clamp(t, 0.0, 1.0);
                float r = clamp(0.1357 + x * (4.6153 + x * (-42.6603 + x * (132.1310 + x * (-152.9423 + x * 59.2863)))), 0.0, 1.0);
                float g = clamp(0.0914 + x * (2.1941 + x * (4.8429 + x * (-14.1850 + x * (4.2772 + x * 2.8295)))), 0.0, 1.0);
                float b = clamp(0.1066 + x * (12.6419 + x * (-60.5820 + x * (110.3627 + x * (-89.9031 + x * 27.3482)))), 0.0, 1.0);
                return float3(r, g, b);
            }

            vertex PointVertexOut pointCloudVertex(
                PointVertexIn in [[stage_in]],
                constant PointUniforms &u [[buffer(1)]]
            ) {
                PointVertexOut out;
                if (in.position.y < u.yMin || in.position.y > u.yMax) {
                    out.position = float4(2.0, 2.0, 2.0, 1.0);
                    out.pointSize = 0.0;
                    out.color = float4(0.0);
                    out.discarded = 1.0;
                    return out;
                }

                float4 clip = u.mvp * float4(in.position, 1.0);
                out.position = clip;
                float dist = max(clip.w, 0.35);
                out.pointSize = clamp(u.pointSize / dist, 1.5, 22.0);
                out.discarded = 0.0;

                if (u.colorMode > 1.5) {
                    float c = float(in.colorConf.a);
                    if (c >= 1.5) out.color = float4(0.22, 0.90, 0.62, 1.0);
                    else if (c >= 0.5) out.color = float4(1.0, 0.78, 0.20, 1.0);
                    else out.color = float4(1.0, 0.35, 0.35, 1.0);
                } else if (u.colorMode > 0.5) {
                    float t = (in.position.y - u.yMin) / max(u.yMax - u.yMin, 0.01);
                    out.color = float4(turboRamp(t), 1.0);
                } else {
                    out.color = float4(float3(in.colorConf.rgb) / 255.0, 1.0);
                }
                return out;
            }

            fragment float4 pointCloudFragment(
                PointVertexOut in [[stage_in]],
                float2 pointCoord [[point_coord]]
            ) {
                if (in.discarded > 0.5) discard_fragment();
                float2 centered = pointCoord - float2(0.5);
                float d2 = dot(centered, centered);
                if (d2 > 0.25) discard_fragment();
                float alpha = smoothstep(0.25, 0.14, d2);
                return float4(in.color.rgb, alpha);
            }
            """

            guard let library = try? dev.makeLibrary(source: shaderSource, options: nil),
                  let vfn = library.makeFunction(name: "pointCloudVertex"),
                  let ffn = library.makeFunction(name: "pointCloudFragment") else {
                return
            }

            let vdesc = MTLVertexDescriptor()
            vdesc.attributes[0].format = .float3
            vdesc.attributes[0].offset = 0
            vdesc.attributes[0].bufferIndex = 0
            vdesc.attributes[1].format = .uchar4
            vdesc.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
            vdesc.attributes[1].bufferIndex = 0
            vdesc.layouts[0].stride = MemoryLayout<MetalPointVertex>.stride

            let pdesc = MTLRenderPipelineDescriptor()
            pdesc.vertexFunction = vfn
            pdesc.fragmentFunction = ffn
            pdesc.vertexDescriptor = vdesc
            pdesc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            pdesc.colorAttachments[0].isBlendingEnabled = true
            pdesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            pdesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            pdesc.depthAttachmentPixelFormat = view.depthStencilPixelFormat

            pipelineState = try? dev.makeRenderPipelineState(descriptor: pdesc)

            let ddesc = MTLDepthStencilDescriptor()
            ddesc.depthCompareFunction = .less
            ddesc.isDepthWriteEnabled = true
            depthState = dev.makeDepthStencilState(descriptor: ddesc)
        }

        func updatePoints(_ points: [PointCloudPoint]) {
            lastPointCount = points.count
            guard let device, !points.isEmpty else {
                vertexBuffer = nil
                vertexCount = 0
                return
            }

            var lo = points[0].position
            var hi = points[0].position
            var packed: [MetalPointVertex] = []
            packed.reserveCapacity(points.count)
            for p in points {
                lo = simd_min(lo, p.position)
                hi = simd_max(hi, p.position)
                packed.append(MetalPointVertex(
                    position: p.position,
                    colorConf: SIMD4(p.color.x, p.color.y, p.color.z, p.confidence)
                ))
            }

            target = (lo + hi) * 0.5
            let extent = simd_length(hi - lo)
            if distance == 4.6 || distance <= 0.1 {
                distance = max(extent * 0.85, 1.4)
            }

            vertexCount = packed.count
            let size = packed.count * MemoryLayout<MetalPointVertex>.stride
            vertexBuffer = device.makeBuffer(bytes: packed, length: size, options: .storageModeShared)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let commandQueue,
                  let pipelineState,
                  let depthState,
                  let rpd = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmdBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: rpd) else {
                return
            }

            if let vertexBuffer, vertexCount > 0 {
                let aspect = Float(max(view.drawableSize.width, 1) / max(view.drawableSize.height, 1))
                let proj = perspective(fovY: Float.pi / 3.2, aspect: aspect, nearZ: 0.05, farZ: 100.0)
                let eye = target + SIMD3<Float>(
                    distance * cos(pitch) * sin(yaw),
                    distance * sin(pitch),
                    distance * cos(pitch) * cos(yaw)
                )
                let viewMat = lookAt(eye: eye, center: target, up: SIMD3(0, 1, 0))
                var uniforms = PointUniforms(
                    mvp: proj * viewMat,
                    pointSize: pointSize,
                    yMin: yMin,
                    yMax: yMax,
                    colorMode: colorMode
                )

                encoder.setRenderPipelineState(pipelineState)
                encoder.setDepthStencilState(depthState)
                encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<PointUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: vertexCount)
            }

            encoder.endEncoding()
            cmdBuffer.present(drawable)
            cmdBuffer.commit()
        }

        @objc func handlePan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            yaw -= Float(t.x) * 0.008
            pitch = max(-1.45, min(1.45, pitch + Float(t.y) * 0.008))
            g.setTranslation(.zero, in: g.view)
        }

        @objc func handleTranslate(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
            let up = SIMD3<Float>(0, 1, 0)
            let factor = distance * 0.0018
            target -= right * Float(t.x) * factor
            target += up * Float(t.y) * factor
            g.setTranslation(.zero, in: g.view)
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            distance = max(0.4, min(40.0, distance / Float(g.scale)))
            g.scale = 1.0
        }

        @objc func handleReset() {
            yaw = 0.65
            pitch = 0.42
            distance = 4.2
        }

        private func perspective(fovY: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
            let ys = 1 / tanf(fovY * 0.5)
            let xs = ys / aspect
            let zs = farZ / (nearZ - farZ)
            return simd_float4x4(
                SIMD4(xs, 0, 0, 0),
                SIMD4(0, ys, 0, 0),
                SIMD4(0, 0, zs, -1),
                SIMD4(0, 0, zs * nearZ, 0)
            )
        }

        private func lookAt(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
            let z = simd_normalize(eye - center)
            let x = simd_normalize(simd_cross(up, z))
            let y = simd_cross(z, x)
            return simd_float4x4(
                SIMD4(x.x, y.x, z.x, 0),
                SIMD4(x.y, y.y, z.y, 0),
                SIMD4(x.z, y.z, z.z, 0),
                SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)
            )
        }
    }
}
