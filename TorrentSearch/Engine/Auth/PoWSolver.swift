import Foundation
import BigInt

/// 通用 RSW（重复平方）PoW 求解器：给定 N、x、t，计算 y = x^(2^t) mod N 的十六进制结果
enum PoWSolver {
    static func solveRSW(N: String, x: String, t: Int) async throws -> String {
        guard let modulus = BigUInt(N, radix: 16), modulus > 0,
              var y = BigUInt(x, radix: 16) else {
            throw EngineError.powFailed(reason: "挑战参数 N/x 不是有效的十六进制整数")
        }
        guard t > 0 else {
            throw EngineError.powFailed(reason: "挑战步数 t 无效")
        }

        let chunk = 4096
        var done = 0
        while done < t {
            if Task.isCancelled { throw EngineError.cancelled }
            let end = min(done + chunk, t)
            for _ in done..<end {
                y = (y * y) % modulus
            }
            done = end
            await Task.yield()
        }
        return String(y, radix: 16)
    }
}
