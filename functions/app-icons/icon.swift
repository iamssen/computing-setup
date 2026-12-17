// 앱 아이콘을 SVG에서 렌더링하고 앱에 적용하는 AppKit helper. main.sh가 `swift icon.swift ...`로 실행한다.
//   icon.swift render <svg> <png>   1024×1024 SVG를 같은 크기의 PNG로 렌더링한다
//   icon.swift apply <app> <png>    PNG를 앱 아이콘으로 적용하고 결과(matched | applied)를 출력한다
//
// 실패하면 이유를 stderr에 쓰고 1로 끝난다. 인자가 틀리면 2로 끝난다.
// 비교와 적용 규칙은 mini-launch의 Apply App Icons(AppIconUpdater.m)를 옮긴 것이다.
import AppKit

let side = 1024

struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// sRGB의 premultiplied RGBA 비트맵에 그린다.
// 렌더링 결과를 저장할 때와 아이콘을 비교할 때 같은 함수를 써서 인코딩과 색 공간 차이를 없앤다.
func draw(_ image: NSImage, size: Int) -> CGContext? {
    var rect = NSRect(x: 0, y: 0, width: size, height: size)
    guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context
}

func pixels(_ image: NSImage, size: Int) -> Data? {
    guard let context = draw(image, size: size), let data = context.data else { return nil }
    return Data(bytes: data, count: size * size * 4)
}

// SVG를 PNG로 렌더링한다. 아이콘의 여백 규칙(1024×1024 캔버스)을 지키지 않은 SVG는 거부한다.
// macOS는 이미지 전체를 아이콘 칸으로 쓰므로, 크기가 다르면 몸체가 다른 앱 아이콘과 다른 크기로 보인다.
func render(svg: URL, png: URL) throws {
    guard let image = NSImage(contentsOf: svg), image.isValid else { throw Failure("Could not read \(svg.path).") }
    guard image.size == NSSize(width: side, height: side) else {
        let size = "\(Int(image.size.width))×\(Int(image.size.height))"
        throw Failure("\(svg.lastPathComponent) must be \(side)×\(side), not \(size).")
    }
    guard let rendered = draw(image, size: side)?.makeImage(),
          let data = NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
    else { throw Failure("Could not render \(svg.path).") }
    do {
        try data.write(to: png, options: .atomic)
    } catch {
        throw Failure("Could not write \(png.path): \(error.localizedDescription)")
    }
}

// 폴더(앱 번들)의 Finder 사용자 아이콘을 icns 데이터로 읽는다. 사용자 아이콘이 없거나 읽을 수 없으면 nil이다.
// FinderInfo의 hasCustomIcon 플래그를 확인한 뒤, 폴더 안 "Icon\r" 파일의 resource fork에서 icns 리소스를 꺼낸다.
func customIcon(_ folder: URL) -> Data? {
    var info = [UInt8](repeating: 0, count: 32)
    let size = getxattr(folder.path, "com.apple.FinderInfo", &info, info.count, 0, 0)
    // finderFlags(8~9번째 바이트, big-endian)의 kHasCustomIcon(0x0400)
    guard size >= 10, info[8] & 0x04 != 0 else { return nil }
    let fork = folder.appendingPathComponent("Icon\r").path + "/..namedfork/rsrc"
    guard let data = FileManager.default.contents(atPath: fork) else { return nil }
    return iconResource([UInt8](data))
}

// resource fork에서 사용자 아이콘 리소스('icns', id -16455)의 데이터를 꺼낸다.
// Resource Manager API는 deprecated이고 Swift에서 쓰기 번거로워서 형식을 직접 읽는다.
// 헤더: 데이터 영역 오프셋, 맵 오프셋. 맵 +24: 타입 목록 오프셋. 타입 항목: 이름 4바이트, 개수-1, 참조 목록 오프셋.
// 참조 항목: id, 이름 오프셋, 속성 1바이트 + 데이터 오프셋 3바이트. 데이터: 길이 4바이트 + 내용.
func iconResource(_ bytes: [UInt8]) -> Data? {
    func u16(_ offset: Int) -> Int? {
        offset >= 0 && offset + 2 <= bytes.count ? Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) : nil
    }
    func u32(_ offset: Int) -> Int? {
        guard let high = u16(offset), let low = u16(offset + 2) else { return nil }
        return high << 16 | low
    }
    guard let dataOffset = u32(0), let mapOffset = u32(4), let typeListOffset = u16(mapOffset + 24) else { return nil }
    let typeList = mapOffset + typeListOffset
    // 개수는 "개수 - 1"로 저장되고, 0xFFFF는 타입이 하나도 없다는 뜻이다.
    guard let lastType = u16(typeList), lastType != 0xFFFF else { return nil }
    for index in 0...lastType {
        let entry = typeList + 2 + index * 8
        guard entry + 8 <= bytes.count else { return nil }
        guard bytes[entry..<entry + 4].elementsEqual("icns".utf8),
              let lastReference = u16(entry + 4), let referenceList = u16(entry + 6) else { continue }
        for reference in 0...lastReference {
            let item = typeList + referenceList + reference * 12
            guard let id = u16(item), let attributes = u32(item + 4) else { return nil }
            guard Int16(truncatingIfNeeded: id) == -16455 else { continue }
            let start = dataOffset + (attributes & 0xFF_FFFF)
            guard let length = u32(start), start + 4 + length <= bytes.count else { return nil }
            return Data(bytes[(start + 4)..<(start + 4 + length)])
        }
    }
    return nil
}

// icns 데이터가 같거나, 32px와 1024px로 그린 픽셀이 두 크기 모두 같으면 일치로 본다.
// 사용자 아이콘이 없으면(current가 nil) 시스템이 보여 주는 아이콘(displayed)과 비교한다.
func matches(_ expected: Data, _ current: Data?, displayed: NSImage?) -> Bool {
    if let current, current == expected { return true }
    guard let actual = current.flatMap({ NSImage(data: $0) }) ?? displayed,
          let target = NSImage(data: expected) else { return false }
    for size in [32, 1024] {
        guard let a = pixels(target, size: size), let b = pixels(actual, size: size), a == b else { return false }
    }
    return true
}

// NSWorkspace의 실행 앱 목록은 main run loop가 돌 때만 갱신되므로 기다릴 때는 run loop를 돌린다.
func wait(seconds: TimeInterval) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

final class LaunchResult: @unchecked Sendable {
    var error: Error?
}

func apply(app: URL, png: URL) throws -> String {
    let values = try? app.resourceValues(forKeys: [.isApplicationKey])
    guard values?.isApplication == true, app.pathExtension.lowercased() == "app" else {
        throw Failure("The app was not found: \(app.path)")
    }
    let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    guard let bytes = try? Data(contentsOf: png), bytes.starts(with: signature),
          let image = NSImage(data: bytes), image.isValid else { throw Failure("Could not read the PNG: \(png.path)") }

    // setIcon이 PNG에서 만드는 icns를 기준으로 비교하려고, 임시 폴더에 같은 이미지를 먼저 적용해 본다.
    let workspace = NSWorkspace.shared
    let fileManager = FileManager.default
    let reference = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fileManager.createDirectory(at: reference, withIntermediateDirectories: false)
    defer { try? fileManager.removeItem(at: reference) }
    guard workspace.setIcon(image, forFile: reference.path, options: []), let expected = customIcon(reference) else {
        throw Failure("Could not create the reference icon.")
    }
    let current = customIcon(app)
    if matches(expected, current, displayed: current == nil ? workspace.icon(forFile: app.path) : nil) {
        return "matched"
    }

    // 실행 중인 앱은 아이콘을 바꿔도 Dock에 반영되지 않으므로, 정상 종료를 요청하고 최대 10초 기다린다.
    let bundlePath = app.resolvingSymlinksInPath().standardizedFileURL.path
    func running() -> [NSRunningApplication] {
        workspace.runningApplications.filter {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == bundlePath
        }
    }
    let instances = running()
    for instance in instances where !instance.terminate() && !instance.isTerminated {
        throw Failure("The app refused to quit; skipped.")
    }
    let deadline = Date().addingTimeInterval(10)
    while !running().isEmpty {
        if Date() >= deadline { throw Failure("The app did not quit within 10 seconds; skipped.") }
        wait(seconds: 0.1)
    }

    let applied = workspace.setIcon(image, forFile: app.path, options: [])
        && matches(expected, customIcon(app), displayed: nil)

    // 종료했던 앱은 아이콘 적용에 실패했더라도 다시 연다.
    if !instances.isEmpty {
        let result = LaunchResult()
        let done = DispatchSemaphore(value: 0)
        workspace.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            result.error = error
            done.signal()
        }
        while done.wait(timeout: .now()) == .timedOut { wait(seconds: 0.1) }
        if let error = result.error {
            throw Failure((applied ? "Applied the icon, but" : "Could not apply the icon, and")
                + " could not reopen the app: \(error.localizedDescription)")
        }
    }
    guard applied else { throw Failure("Could not apply the icon.") }
    return "applied"
}

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    switch (arguments.first, arguments.count) {
    case ("render", 3):
        try render(svg: URL(fileURLWithPath: arguments[1]), png: URL(fileURLWithPath: arguments[2]))
    case ("apply", 3):
        print(try apply(app: URL(fileURLWithPath: arguments[1]), png: URL(fileURLWithPath: arguments[2])))
    default:
        FileHandle.standardError.write(Data("Usage: icon.swift <render <svg> <png> | apply <app> <png>>\n".utf8))
        exit(2)
    }
} catch let failure as Failure {
    FileHandle.standardError.write(Data((failure.message + "\n").utf8))
    exit(1)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
