import Foundation

/// A value on the MAKI stack. Objects are shared; numbers and strings are copied.
enum MakiValue {
    case boolean(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case object(MakiObject?)

    var int: Int {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(value)
        case .boolean(let value): return value ? 1 : 0
        case .string(let value): return Int(value) ?? 0
        case .object: return 0
        }
    }
    var double: Double {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        case .boolean(let value): return value ? 1 : 0
        case .string(let value): return Double(value) ?? 0
        case .object: return 0
        }
    }
    var string: String {
        switch self {
        case .string(let value): return value
        case .int(let value): return String(value)
        case .double(let value): return String(value)
        case .boolean(let value): return value ? "1" : "0"
        case .object: return ""
        }
    }
    var boolean: Bool {
        switch self {
        case .boolean(let value): return value
        case .int(let value): return value != 0
        case .double(let value): return value != 0
        case .string(let value): return !value.isEmpty
        case .object(let object): return object != nil
        }
    }
    var object: MakiObject? {
        if case .object(let object) = self { return object }
        return nil
    }

    func adding(_ other: MakiValue) -> MakiValue {
        if case .string(let lhs) = self { return .string(lhs + other.string) }
        if case .string(let rhs) = other { return .string(string + rhs) }
        if case .double = self { return .double(double + other.double) }
        if case .double = other { return .double(double + other.double) }
        return .int(int + other.int)
    }

    func stepped(_ delta: Int) -> MakiValue {
        if case .double(let value) = self { return .double(value + Double(delta)) }
        return .int(int + delta)
    }
}

final class MakiSlot {
    var value: MakiValue
    init(_ value: MakiValue) { self.value = value }
}

struct MakiFault: Error, CustomStringConvertible {
    var description: String
    init(_ text: String) { description = text }
}

private struct MakiMethod {
    var name: String
    var kind: MakiKind
}

private struct MakiOp {
    var opcode: UInt8
    var arg: Int?
    /// Argument count from the stack-protection word, when the compiler wrote one.
    var argc: Int?
}

private struct MakiBinding {
    var variable: Int
    var method: Int
    var command: Int
}

/// One compiled `.maki` script.
final class MakiProgram {
    let name: String
    fileprivate let methods: [MakiMethod]
    fileprivate let ops: [MakiOp]
    fileprivate let bindings: [MakiBinding]
    fileprivate let classes: [String]
    private let variables: [MakiValue]
    private let guids: [String]

    fileprivate init(name: String, methods: [MakiMethod], ops: [MakiOp], bindings: [MakiBinding], classes: [String], variables: [MakiValue], guids: [String]) {
        self.name = name
        self.methods = methods
        self.ops = ops
        self.bindings = bindings
        self.classes = classes
        self.variables = variables
        self.guids = guids
    }

    static func load(_ data: Data, name: String) throws -> MakiProgram {
        var reader = Reader(data)
        let magic = try reader.bytes(2)
        guard magic == [0x46, 0x47] else { throw MakiFault("not a maki script") }
        _ = try reader.u16()
        _ = try reader.u32()
        let classCount = try reader.u32()
        var classes: [String] = []
        for _ in 0..<classCount { classes.append(try reader.guid()) }
        let methodCount = try reader.u32()
        var methods: [MakiMethod] = []
        for _ in 0..<methodCount {
            let type = Int(try reader.u16() & 0xff)
            _ = try reader.u16()
            let method = try reader.string().lowercased()
            let kind = type < classes.count ? MakiKind.from(guid: classes[type]) : .object
            methods.append(MakiMethod(name: method, kind: kind))
        }
        let variableCount = try reader.u32()
        var variables: [MakiValue] = []
        var guids: [String] = []
        for _ in 0..<variableCount {
            let type = Int(try reader.u8())
            let object = try reader.u8() != 0
            let subclass = try reader.u16()
            let low = try reader.u16()
            let high = try reader.u16()
            _ = try reader.u16()
            _ = try reader.u16()
            _ = try reader.u8()
            _ = try reader.u8()
            if (object || subclass != 0), type < classes.count {
                variables.append(.object(nil))
                guids.append(classes[type])
            } else {
                guids.append("")
                switch type {
                case 5: variables.append(.boolean(low != 0))
                case 3, 4: variables.append(.double(Self.float(low, high)))
                case 6: variables.append(.string(""))
                default: variables.append(.int(Int(low)))
                }
            }
        }
        let stringCount = try reader.u32()
        for _ in 0..<stringCount {
            let index = Int(try reader.u32())
            let text = try reader.string()
            if variables.indices.contains(index) { variables[index] = .string(text) }
        }
        var commands: [(op: UInt8, arg: Int?, argc: Int?, at: Int)] = []
        let bindingCount = try reader.u32()
        var rawBindings: [(Int, Int, Int)] = []
        for _ in 0..<bindingCount {
            rawBindings.append((Int(try reader.u32()), Int(try reader.u32()), Int(try reader.u32())))
        }
        let codeBytes = Int(try reader.u32())
        let codeStart = reader.pos
        while reader.pos < codeStart + codeBytes {
            let at = reader.pos - codeStart
            let opcode = try reader.u8()
            var arg: Int?
            var argc: Int?
            if Self.takesArgument(opcode) {
                if Self.isJump(opcode) {
                    arg = at + 5 + Int(try reader.i32())
                } else {
                    arg = Int(try reader.u32())
                }
                if reader.pos + 4 <= codeStart + codeBytes {
                    let mark = try reader.peekU32()
                    if mark >= 0xffff0000 && mark <= 0xffff0010 {
                        argc = Int(try reader.u32() & 0xffff)
                    }
                }
                if opcode == 112 { argc = Int(try reader.u8()) }
            }
            commands.append((opcode, arg, argc, at))
        }
        var commandAt: [Int: Int] = [:]
        for (index, command) in commands.enumerated() { commandAt[command.at] = index }
        let ops = commands.map { command -> MakiOp in
            var arg = command.arg
            if Self.isJump(command.op), let target = arg { arg = commandAt[target] ?? -1 }
            return MakiOp(opcode: command.op, arg: arg, argc: command.argc)
        }
        let bindings = rawBindings.compactMap { variable, method, at -> MakiBinding? in
            guard let command = commandAt[at] else { return nil }
            return MakiBinding(variable: variable, method: method, command: command)
        }
        return MakiProgram(name: name, methods: methods, ops: ops, bindings: bindings, classes: classes, variables: variables, guids: guids)
    }

    func makeSlots(system: MakiObject) -> [MakiSlot] {
        variables.enumerated().map { index, value in
            if index < guids.count, MakiKind.from(guid: guids[index]) == .system { return MakiSlot(.object(system)) }
            return MakiSlot(value)
        }
    }

    fileprivate func execute(from start: Int, slots: [MakiSlot], args: [MakiValue], runtime: MakiRuntime) throws {
        var stack: [MakiSlot] = args.reversed().map { MakiSlot($0) }
        var calls: [Int] = []
        var ip = start
        var steps = 0
        while ops.indices.contains(ip) {
            steps += 1
            if steps > 250_000 { throw MakiFault("ran too long") }
            let op = ops[ip]
            var next = ip + 1
            switch op.opcode {
            case 1:
                guard let index = op.arg, slots.indices.contains(index) else { throw MakiFault("push") }
                stack.append(slots[index])
            case 2:
                guard !stack.isEmpty else { throw MakiFault("pop") }
                stack.removeLast()
            case 3:
                guard let index = op.arg, slots.indices.contains(index), let value = stack.popLast() else { throw MakiFault("popTo") }
                slots[index].value = value.value
            case 8, 9, 10, 11, 12, 13:
                guard stack.count >= 2 else { throw MakiFault("compare") }
                let rhs = stack.removeLast().value, lhs = stack.removeLast().value
                let result: Bool
                switch op.opcode {
                case 8: result = Self.same(lhs, rhs)
                case 9: result = !Self.same(lhs, rhs)
                case 10: result = lhs.double > rhs.double
                case 11: result = lhs.double >= rhs.double
                case 12: result = lhs.double < rhs.double
                default: result = lhs.double <= rhs.double
                }
                stack.append(MakiSlot(.boolean(result)))
            case 16, 17:
                guard let value = stack.popLast() else { throw MakiFault("jump") }
                let take = op.opcode == 16 ? !value.value.boolean : value.value.boolean
                if take { next = op.arg ?? next }
            case 18:
                next = op.arg ?? next
            case 24, 112:
                guard let index = op.arg, methods.indices.contains(index) else { throw MakiFault("call") }
                let method = methods[index]
                let count = op.argc ?? Self.arity(method)
                guard stack.count > count else { throw MakiFault("call \(method.name)") }
                var values: [MakiValue] = []
                for _ in 0..<count { values.append(stack.removeLast().value) }
                let object = stack.removeLast().value.object
                stack.append(MakiSlot(makiInvoke(method.name, object, values, runtime)))
            case 25:
                guard let target = op.arg, target >= 0 else { throw MakiFault("call") }
                calls.append(ip + 1)
                next = target
            case 33:
                if calls.isEmpty { return }
                next = calls.removeLast()
            case 40:
                break
            case 48:
                guard stack.count >= 2 else { throw MakiFault("mov") }
                let source = stack.removeLast()
                let dest = stack.removeLast()
                dest.value = source.value
                stack.append(dest)
            case 56, 57, 58, 59:
                guard let slot = stack.last else { throw MakiFault("inc") }
                let delta = (op.opcode == 56 || op.opcode == 58) ? 1 : -1
                let updated = slot.value.stepped(delta)
                if op.opcode == 58 || op.opcode == 59 {
                    slot.value = updated
                } else {
                    let old = slot.value
                    slot.value = updated
                    stack[stack.count - 1] = MakiSlot(old)
                }
            case 64, 65, 66, 67, 68, 72, 73, 80, 81, 88, 89, 90, 91:
                guard stack.count >= 2 else { throw MakiFault("math") }
                let rhs = stack.removeLast().value, lhs = stack.removeLast().value
                stack.append(MakiSlot(Self.math(op.opcode, lhs, rhs)))
            case 74:
                guard let value = stack.popLast() else { throw MakiFault("not") }
                stack.append(MakiSlot(.boolean(!value.value.boolean)))
            case 75:
                guard let value = stack.popLast() else { throw MakiFault("not") }
                stack.append(MakiSlot(.int(~value.value.int)))
            case 76:
                guard let value = stack.popLast() else { throw MakiFault("neg") }
                if case .double(let number) = value.value { stack.append(MakiSlot(.double(-number))) }
                else { stack.append(MakiSlot(.int(-value.value.int))) }
            case 96:
                let guid = op.arg.flatMap { classes.indices.contains($0) ? classes[$0] : nil } ?? ""
                stack.append(MakiSlot(.object(makiMake(guid, runtime))))
            case 97:
                guard let slot = stack.popLast() else { throw MakiFault("delete") }
                slot.value.object?.stop()
                slot.value = .object(nil)
                stack.append(MakiSlot(.int(0)))
            case 0:
                break
            default:
                throw MakiFault("opcode \(op.opcode)")
            }
            ip = next
        }
    }

    func deliver(_ event: String, from object: MakiObject, slots: [MakiSlot], args: [MakiValue], runtime: MakiRuntime) throws {
        for binding in bindings {
            guard methods.indices.contains(binding.method), methods[binding.method].name == event else { continue }
            guard slots.indices.contains(binding.variable), slots[binding.variable].value.object === object else { continue }
            try execute(from: binding.command, slots: slots, args: args, runtime: runtime)
        }
    }

    /// The compiler's injected `2 + 3` shape: push, push, add, mov.
    static func selfCheck() -> Bool {
        var bytes = Data([0x46, 0x47, 0x03, 0x04, 23, 0, 0, 0])
        bytes.append(u32: 1)
        bytes.append(contentsOf: guid("D6F50F64-93FA-49B7-93F1-BA66EFAE3E98"))
        bytes.append(u32: 1)
        bytes.append(u16: 0)
        bytes.append(u16: 0)
        bytes.append(u16: 14)
        bytes.append(contentsOf: Array("onscriptloaded".utf8))
        bytes.append(u32: 4)
        func variable(_ type: UInt8, _ object: UInt8, _ low: UInt16) {
            bytes.append(type)
            bytes.append(object)
            bytes.append(u16: 0)
            bytes.append(u16: low)
            bytes.append(u16: 0)
            bytes.append(u16: 0)
            bytes.append(u16: 0)
            bytes.append(0)
            bytes.append(0)
        }
        variable(0, 1, 0)
        variable(2, 0, 2)
        variable(2, 0, 3)
        variable(2, 0, 0)
        bytes.append(u32: 0)
        bytes.append(u32: 1)
        bytes.append(u32: 0)
        bytes.append(u32: 0)
        bytes.append(u32: 0)
        let code = Data([1, 3, 0, 0, 0, 1, 2, 0, 0, 0, 1, 1, 0, 0, 0, 64, 48, 2, 33])
        bytes.append(u32: UInt32(code.count))
        bytes.append(code)
        guard let program = try? MakiProgram.load(bytes, name: "check") else { return false }
        let system = MakiObject(kind: .system, id: "", guid: MakiKind.system.guid)
        let slots = program.makeSlots(system: system)
        let runtime = MakiRuntime()
        guard (try? program.deliver("onscriptloaded", from: system, slots: slots, args: [], runtime: runtime)) != nil else { return false }
        return slots[3].value.int == 5
    }

    private static func float(_ low: UInt16, _ high: UInt16) -> Double {
        if low == 0 && high == 0 { return 0 }
        let exponent = Int((high & 0xff80) >> 7)
        let mantissa = (Int(0x80 | (high & 0x7f)) << 16) | Int(low)
        return Double(mantissa) * pow(2, Double(exponent - 0x96))
    }

    private static func takesArgument(_ opcode: UInt8) -> Bool {
        switch opcode {
        case 1, 3, 16, 17, 18, 24, 25, 96, 112: return true
        default: return false
        }
    }

    private static func isJump(_ opcode: UInt8) -> Bool {
        opcode == 16 || opcode == 17 || opcode == 18 || opcode == 25
    }

    private static func arity(_ method: MakiMethod) -> Int {
        if method.name == "getcontainer" && method.kind == .layout { return 0 }
        let table: [String: Int] = [
            "getcontainer": 1, "getlayout": 1, "getobject": 1, "findobject": 1, "newgroup": 1,
            "setdelay": 1, "setspeed": 1, "setstartframe": 1, "setendframe": 1, "gotoframe": 1,
            "setalpha": 1, "setactivated": 1, "settext": 1, "setalternatetext": 1,
            "setxmlparam": 2, "getxmlparam": 1, "init": 1, "messagebox": 4, "navigateurl": 1,
            "integertostring": 1, "integertotime": 1, "integertolongtime": 1, "stringtointeger": 1,
            "strlen": 1, "strleft": 2, "gettoken": 3, "getprivateint": 3, "setprivateint": 3,
            "onnotify": 4, "onsetposition": 1, "onsetfinalposition": 1, "onleftbuttondown": 2
        ]
        return table[method.name] ?? 0
    }

    private static func same(_ lhs: MakiValue, _ rhs: MakiValue) -> Bool {
        if case .object(let left) = lhs, case .object(let right) = rhs { return left === right }
        if case .object(let left) = lhs { return left == nil && rhs.double == 0 }
        if case .object(let right) = rhs { return right == nil && lhs.double == 0 }
        if case .string(let left) = lhs, case .string(let right) = rhs { return left == right }
        return lhs.double == rhs.double
    }

    private static func math(_ opcode: UInt8, _ lhs: MakiValue, _ rhs: MakiValue) -> MakiValue {
        switch opcode {
        case 64: return lhs.adding(rhs)
        case 65: return subtract(lhs, rhs)
        case 66: return scale(lhs, rhs, *)
        case 67:
            if rhs.double == 0 { return .int(0) }
            if case .int = lhs, case .int = rhs { return .int(lhs.int / rhs.int) }
            return .double(lhs.double / rhs.double)
        case 68:
            if rhs.int == 0 { return .int(0) }
            return .int(lhs.int % rhs.int)
        case 72: return .int(lhs.int & rhs.int)
        case 73: return .int(lhs.int | rhs.int)
        case 80: return .boolean(lhs.boolean && rhs.boolean)
        case 81: return .boolean(lhs.boolean || rhs.boolean)
        case 88, 90: return .int(lhs.int << rhs.int)
        default: return .int(lhs.int >> rhs.int)
        }
    }

    private static func subtract(_ lhs: MakiValue, _ rhs: MakiValue) -> MakiValue {
        if case .double = lhs { return .double(lhs.double - rhs.double) }
        if case .double = rhs { return .double(lhs.double - rhs.double) }
        return .int(lhs.int - rhs.int)
    }

    private static func scale(_ lhs: MakiValue, _ rhs: MakiValue, _ op: (Double, Double) -> Double) -> MakiValue {
        if case .double = lhs { return .double(op(lhs.double, rhs.double)) }
        if case .double = rhs { return .double(op(lhs.double, rhs.double)) }
        return .int(lhs.int * rhs.int)
    }
}

private struct Reader {
    var data: Data
    var pos = 0
    init(_ data: Data) { self.data = data }

    mutating func u8() throws -> UInt8 {
        guard pos < data.count else { throw MakiFault("truncated maki") }
        let value = data[pos]
        pos += 1
        return value
    }
    mutating func u16() throws -> UInt16 { UInt16(try u8()) | (UInt16(try u8()) << 8) }
    mutating func u32() throws -> UInt32 { UInt32(try u16()) | (UInt32(try u16()) << 16) }
    mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
    mutating func peekU32() throws -> UInt32 {
        let saved = pos
        let value = try u32()
        pos = saved
        return value
    }
    mutating func bytes(_ count: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        for _ in 0..<count { out.append(try u8()) }
        return out
    }
    mutating func string() throws -> String {
        let count = Int(try u16())
        let raw = try bytes(count)
        return String(bytes: raw, encoding: .isoLatin1) ?? ""
    }
    mutating func guid() throws -> String {
        let d1 = try u32(), d2 = try u16(), d3 = try u16()
        let rest = try bytes(8)
        return String(format: "%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X",
                      d1, d2, d3, rest[0], rest[1], rest[2], rest[3], rest[4], rest[5], rest[6], rest[7])
    }
}

private extension Data {
    mutating func append(u16 value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8(value >> 8))
    }
    mutating func append(u32 value: UInt32) {
        append(u16: UInt16(value & 0xffff))
        append(u16: UInt16(value >> 16))
    }
}

private func guid(_ text: String) -> [UInt8] {
    let hex = text.replacingOccurrences(of: "-", with: "")
    var bytes: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
        index = next
    }
    func swap(_ range: Range<Int>) { bytes.replaceSubrange(range, with: bytes[range].reversed()) }
    swap(0..<4)
    swap(4..<6)
    swap(6..<8)
    return bytes
}
