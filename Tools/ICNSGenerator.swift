import Foundation

guard CommandLine.arguments.count == 3 else { exit(2) }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let png = try? Data(contentsOf: input) else { exit(3) }

func bigEndianBytes(_ value: UInt32) -> [UInt8] {
    let value = value.bigEndian
    return withUnsafeBytes(of: value) { Array($0) }
}

// Modern ICNS files may embed PNG data directly. "ic10" is the 1024×1024 slot.
var data = Data("icns".utf8)
data.append(contentsOf: bigEndianBytes(UInt32(16 + png.count)))
data.append(Data("ic10".utf8))
data.append(contentsOf: bigEndianBytes(UInt32(8 + png.count)))
data.append(png)
do {
    try data.write(to: output, options: .atomic)
} catch {
    exit(4)
}
