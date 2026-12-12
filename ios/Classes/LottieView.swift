#if os(iOS)
    import Flutter
#else
    import FlutterMacOS
#endif
import Lottie

public class LottieView: NSObject, FlutterPlatformView, FlutterStreamHandler {
    let frame: CGRect
    let viewId: Int64
    let registrar: FlutterPluginRegistrar
    let animationView: LottieAnimationView
    var eventSink: FlutterEventSink?
    private var animationLoadToken = 0
    private var methodChannel: FlutterMethodChannel?
    private var eventChannel: FlutterEventChannel?

    init(_ frame: CGRect, viewId: Int64, args: Any?, registrar: FlutterPluginRegistrar) {
        self.frame = frame
        self.viewId = viewId
        self.registrar = registrar
        self.animationView = LottieAnimationView(frame: frame)
        super.init()
        create(args: args)
    }

    // The binary messenger keeps channel handlers until they are removed, so
    // they reference this view weakly and are removed once it is released.
    deinit {
        methodChannel?.setMethodCallHandler(nil)
        eventChannel?.setStreamHandler(nil)
    }

    func create(args: Any?) {
        let channel = FlutterMethodChannel(
            name: "de.lotum/lottie_native_\(viewId)",
            binaryMessenger: registrar.messenger()
        )
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(FlutterMethodNotImplemented)
                return
            }
            self.methodCall(call: call, result: result)
        }
        methodChannel = channel

        let stateChannel = FlutterEventChannel(
            name: "de.lotum/lottie_native_state_\(viewId)",
            binaryMessenger: registrar.messenger()
        )
        stateChannel.setStreamHandler(WeakStreamHandler(self))
        eventChannel = stateChannel

        if let argsDict = args as? [String: Any] {
            let url = argsDict["url"] as? String ?? nil
            let filePath = argsDict["filePath"] as? String ?? nil
            let json = argsDict["json"] as? String ?? nil
            let loop = argsDict["loop"] as? Bool ?? false
            let reverse = argsDict["reverse"] as? Bool ?? false
            let autoPlay = argsDict["autoPlay"] as? Bool ?? false

            animationView.contentMode = .scaleAspectFit

            if loop {
                animationView.loopMode = LottieLoopMode.loop
            }
            if reverse {
                animationView.loopMode = LottieLoopMode.autoReverse
            }

            if let url, let resolvedUrl = URL(string: url) {
                loadAnimationFromUrl(resolvedUrl, autoPlay: autoPlay)
            } else if let filePath {
                _ = loadAnimationFromAsset(filePath, autoPlay: autoPlay)
            } else if let json {
                _ = loadAnimationFromJson(json, autoPlay: autoPlay)
            }
        }
        
        animationView.animationLoaded = { [weak self] _, _ in
            self?.updateState(state: "loaded")
        }
    }

    public func view() -> UIView {
        return animationView
    }
    
    private func playAnimation() {
        animationView.play(completion: finishedHandler)
        updateState(state: "started")
    }

    private func animationFinished(finished: Bool) {
        updateState(state: finished ? "finished" : "cancelled")
    }

    // A looping animation never completes, so a strong completion would keep
    // this view alive through the animation view.
    private var finishedHandler: LottieCompletionBlock {
        return { [weak self] finished in
            self?.animationFinished(finished: finished)
        }
    }
    
    private func updateState(state: String) {
        if let eventSink = eventSink {
            eventSink(state)
        }
    }

    func methodCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
        let props = call.arguments as? [String: Any] ?? [String: Any]()

        switch call.method {
        case "play":
            animationView.currentProgress = 0
            playAnimation()
            result(nil)
            break
        case "resume":
            playAnimation()
            result(nil)
            break
        case "playWithProgress":
            let toProgress = props["toProgress"] as! CGFloat
            if let fromProgress = props["fromProgress"] as? CGFloat {
                animationView.play(fromProgress: fromProgress, toProgress: toProgress,
                                    completion: finishedHandler)
            } else {
                animationView.play(toProgress: toProgress,
                                    completion: finishedHandler)
            }
            result(nil)
            updateState(state: "started")
            break
        case "playWithFrames":
            let toFrame = props["toFrame"] as! NSNumber
            if let fromFrame = props["fromFrame"] as? NSNumber {
                animationView.play(
                    fromFrame: fromFrame as? AnimationFrameTime,
                    toFrame: AnimationFrameTime(truncating: toFrame),
                    completion: finishedHandler
                )
            } else {
                animationView.play(
                    toFrame: AnimationFrameTime(truncating: toFrame),
                    completion: finishedHandler
                )
            }
            result(nil)
            updateState(state: "started")
            break
        case "stop":
            animationView.stop()
            result(nil)
            break
        case "pause":
            animationView.pause()
            result(nil)
            break
        case "setAnimationSpeed":
            animationView.animationSpeed = props["speed"] as! CGFloat
            result(nil)
            break
        case "setLoopAnimation":
            animationView.loopMode = props["loop"] as! LottieLoopMode
            result(nil)
            break
        case "setAutoReverseAnimation":
            animationView.loopMode = props["reverse"] as! LottieLoopMode
            result(nil)
            break
        case "setAnimationProgress":
            animationView.currentProgress = props["progress"] as! CGFloat
            result(nil)
            break
        case "setProgressWithFrame":
            let frame = props["frame"] as! NSNumber
            animationView.currentProgress = AnimationProgressTime(truncating: frame)
            result(nil)
            break
        case "isAnimationPlaying":
            result(animationView.isAnimationPlaying)
        case "getAnimationDuration":
            result(animationView.animation!.duration)
            break
        case "getAnimationProgress":
            result(animationView.currentProgress)
            break
        case "getAnimationSpeed":
            result(animationView.animationSpeed)
            break
        case "getLoopAnimation":
            result(animationView.loopMode)
            break
        case "getAutoReverseAnimation":
            result(animationView.loopMode)
            break
        case "setValue":
            guard
                let value = props["value"] as? String,
                let keyPath = props["keyPath"] as? String,
                let type = props["type"] as? String
            else {
                result(
                    FlutterError(
                        code: "invalid_arguments",
                        message: "setValue expects string arguments for value, type, and keyPath.",
                        details: props
                    )
                )
                return
            }

            if let error = setValue(type: type, value: value, keyPath: keyPath) {
                result(error)
            } else {
                result(nil)
            }
            break
        case "setAnimationFromUrl":
            setAnimationFromUrl(props, result: result)
            break
        case "setAnimationFromAsset":
            setAnimationFromAsset(props, result: result)
            break
        case "setAnimationFromJson":
            setAnimationFromJson(props, result: result)
            break
        default:
            result(FlutterMethodNotImplemented)
            break
        }
    }

    public func onListen(
        withArguments _: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        eventSink = events
        return nil
    }

    public func onCancel(withArguments _: Any?) -> FlutterError? {
        return nil
    }

    func setValue(type: String, value: String, keyPath: String) -> FlutterError? {
        switch type {
        case "LOTColorValue":
            guard let hexColor = parseColorValue(value) else {
                return FlutterError(
                    code: "invalid_color_value",
                    message: "Expected a color value formatted like 0xff0000ff or #ff0000ff.",
                    details: value
                )
            }

            let valueProvider = ColorValueProvider(hexToColor(hex8: hexColor))
            let keypath = AnimationKeypath(keypath: keyPath + ".Color")
            animationView.setValueProvider(valueProvider, keypath: keypath)
        case "LOTOpacityValue":
            guard let opacity = Double(value) else {
                return FlutterError(
                    code: "invalid_opacity_value",
                    message: "Expected opacity as a decimal string, for example 0.1.",
                    details: value
                )
            }

            let valueProvider = FloatValueProvider(CGFloat(opacity) * 100)
            let keypath = AnimationKeypath(keypath: keyPath + ".Opacity")
            animationView.setValueProvider(valueProvider, keypath: keypath)
        default:
            return FlutterError(
                code: "unsupported_value_type",
                message: "Unsupported value type: \(type)",
                details: type
            )
        }

        return nil
    }

    private func parseColorValue(_ value: String) -> UInt32? {
        if value.hasPrefix("0x") || value.hasPrefix("0X") {
            return UInt32(value.dropFirst(2), radix: 16)
        }

        if value.hasPrefix("#") {
            return UInt32(value.dropFirst(), radix: 16)
        }

        return UInt32(value, radix: 16)
    }

    private func resetAnimationPlayback() {
        animationView.stop()
        animationView.currentProgress = 0
    }

    private func nextAnimationLoadToken() -> Int {
        animationLoadToken += 1
        return animationLoadToken
    }

    private func invalidatePendingAnimationLoads() {
        _ = nextAnimationLoadToken()
    }

    private func setAnimationFromUrl(
        _ props: [String: Any],
        result: @escaping FlutterResult
    ) {
        guard
            let urlString = props["url"] as? String,
            let url = URL(string: urlString)
        else {
            result(
                FlutterError(
                    code: "invalid_arguments",
                    message: "setAnimationFromUrl expects a valid string url argument.",
                    details: props
                )
            )
            return
        }

        resetAnimationPlayback()
        loadAnimationFromUrl(url, result: result)
    }

    private func setAnimationFromAsset(
        _ props: [String: Any],
        result: FlutterResult
    ) {
        guard let filePath = props["filePath"] as? String else {
            result(
                FlutterError(
                    code: "invalid_arguments",
                    message: "setAnimationFromAsset expects a string filePath argument.",
                    details: props
                )
            )
            return
        }

        invalidatePendingAnimationLoads()
        resetAnimationPlayback()
        guard loadAnimationFromAsset(filePath) else {
            result(
                FlutterError(
                    code: "animation_load_failed",
                    message: "Failed to load animation from asset.",
                    details: filePath
                )
            )
            return
        }

        result(nil)
    }

    private func setAnimationFromJson(
        _ props: [String: Any],
        result: FlutterResult
    ) {
        guard let json = props["json"] as? String else {
            result(
                FlutterError(
                    code: "invalid_arguments",
                    message: "setAnimationFromJson expects a string json argument.",
                    details: props
                )
            )
            return
        }

        invalidatePendingAnimationLoads()
        resetAnimationPlayback()
        guard loadAnimationFromJson(json) else {
            result(
                FlutterError(
                    code: "animation_load_failed",
                    message: "Failed to parse animation JSON.",
                    details: nil
                )
            )
            return
        }

        result(nil)
    }

    private func loadAnimationFromUrl(
        _ url: URL,
        autoPlay: Bool = false,
        result: FlutterResult? = nil
    ) {
        let loadToken = nextAnimationLoadToken()

        LottieAnimation.loadedFrom(
            url: url,
            closure: { [weak self] animation in
                guard let self else {
                    result?(nil)
                    return
                }

                if loadToken != self.animationLoadToken {
                    result?(nil)
                    return
                }

                guard let animation else {
                    result?(
                        FlutterError(
                            code: "animation_load_failed",
                            message: "Failed to load animation from URL.",
                            details: url.absoluteString
                        )
                    )
                    return
                }

                self.animationView.animation = animation

                if autoPlay {
                    self.playAnimation()
                }

                result?(nil)
            },
            animationCache: nil
        )
    }

    @discardableResult
    private func loadAnimationFromAsset(
        _ filePath: String,
        autoPlay: Bool = false
    ) -> Bool {
        let key = registrar.lookupKey(forAsset: filePath)
        guard
            let path = Bundle.main.path(forResource: key, ofType: nil),
            let animation = LottieAnimation.filepath(path)
        else {
            return false
        }

        animationView.animation = animation

        if autoPlay {
            playAnimation()
        }

        return true
    }

    @discardableResult
    private func loadAnimationFromJson(
        _ json: String,
        autoPlay: Bool = false
    ) -> Bool {
        guard let animation = try? LottieAnimation.from(data: Data(json.utf8)) else {
            return false
        }

        animationView.animation = animation

        if autoPlay {
            playAnimation()
        }

        return true
    }
}

/// Forwards stream callbacks without retaining the view, because the event
/// channel retains its handler for as long as it is registered.
private final class WeakStreamHandler: NSObject, FlutterStreamHandler {
    private weak var target: FlutterStreamHandler?

    init(_ target: FlutterStreamHandler) {
        self.target = target
    }

    func onListen(
        withArguments arguments: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        return target?.onListen(withArguments: arguments, eventSink: events)
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        return target?.onCancel(withArguments: arguments)
    }
}
