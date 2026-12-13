import CoreGraphics

/// Natural cubic spline used to draw the classic equalizer response curve.
///
/// This is a direct port of Webamp's `EqualizerWindow/spline.js` (itself adapted
/// from morganherlocker/cubic-spline) so our EQ graph matches Winamp pixel-for-
/// pixel. Given sample points `xs`/`ys` it returns an interpolated `y` for every
/// integer `x` in `0...xs.last`.
enum EQSpline {
    static func interpolate(xs: [Double], ys: [Double]) -> [Double] {
        guard xs.count == ys.count, xs.count >= 2, let maxX = xs.last else { return ys }
        let ks = naturalKs(xs: xs, ys: ys)
        var allYs: [Double] = []
        var i = 1
        var x = 0
        while Double(x) <= maxX {
            while i < xs.count - 1 && xs[i] < Double(x) { i += 1 }
            let t = (Double(x) - xs[i - 1]) / (xs[i] - xs[i - 1])
            let a = ks[i - 1] * (xs[i] - xs[i - 1]) - (ys[i] - ys[i - 1])
            let b = -ks[i] * (xs[i] - xs[i - 1]) + (ys[i] - ys[i - 1])
            let q = (1 - t) * ys[i - 1] + t * ys[i] + t * (1 - t) * (a * (1 - t) + b * t)
            allYs.append(q)
            x += 1
        }
        return allYs
    }

    private static func naturalKs(xs: [Double], ys: [Double]) -> [Double] {
        var ks = [Double](repeating: 0, count: xs.count)
        let n = xs.count - 1
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: n + 2), count: n + 1)

        for i in 1..<n {
            matrix[i][i - 1] = 1 / (xs[i] - xs[i - 1])
            matrix[i][i] = 2 * (1 / (xs[i] - xs[i - 1]) + 1 / (xs[i + 1] - xs[i]))
            matrix[i][i + 1] = 1 / (xs[i + 1] - xs[i])
            matrix[i][n + 1] = 3 * ((ys[i] - ys[i - 1]) / ((xs[i] - xs[i - 1]) * (xs[i] - xs[i - 1]))
                + (ys[i + 1] - ys[i]) / ((xs[i + 1] - xs[i]) * (xs[i + 1] - xs[i])))
        }

        matrix[0][0] = 2 / (xs[1] - xs[0])
        matrix[0][1] = 1 / (xs[1] - xs[0])
        matrix[0][n + 1] = (3 * (ys[1] - ys[0])) / ((xs[1] - xs[0]) * (xs[1] - xs[0]))

        matrix[n][n - 1] = 1 / (xs[n] - xs[n - 1])
        matrix[n][n] = 2 / (xs[n] - xs[n - 1])
        matrix[n][n + 1] = (3 * (ys[n] - ys[n - 1])) / ((xs[n] - xs[n - 1]) * (xs[n] - xs[n - 1]))

        return solve(&matrix, &ks)
    }

    private static func solve(_ matrix: inout [[Double]], _ ks: inout [Double]) -> [Double] {
        let m = matrix.count
        for k in 0..<m {
            var iMax = 0
            var vali = -Double.infinity
            for i in k..<m where matrix[i][k] > vali {
                iMax = i
                vali = matrix[i][k]
            }
            matrix.swapAt(k, iMax)

            for i in (k + 1)..<m {
                for j in (k + 1)..<(m + 1) {
                    matrix[i][j] -= matrix[k][j] * (matrix[i][k] / matrix[k][k])
                }
                matrix[i][k] = 0
            }
        }

        var i = m - 1
        while i >= 0 {
            let v = matrix[i][m] / matrix[i][i]
            ks[i] = v
            var j = i - 1
            while j >= 0 {
                matrix[j][m] -= matrix[j][i] * v
                matrix[j][i] = 0
                j -= 1
            }
            i -= 1
        }
        return ks
    }
}
