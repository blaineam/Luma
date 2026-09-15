//
//  ContentAwareFill.swift
//  Luma
//
//  Content-aware fill: PatchMatch synthesis for retouching.
//
//  Cloning copies one patch from one offset, so it repeats whatever was
//  there — fine on flat skin or sky, obvious the moment the surroundings
//  have structure. This synthesises the hole instead, assembling it from
//  many patches sampled all around it, which is what makes a repair follow
//  an edge or a texture gradient rather than stamping over it.
//
//  Two properties matter as much as the quality:
//
//  **It is deterministic.** PatchMatch is a randomised algorithm, and a
//  randomised renderer would give the 1600px preview and the full-resolution
//  save two different repairs — the edit you approved would not be the edit
//  you got. The generator is seeded from the spot itself, so the same spot
//  on the same photo always produces the same pixels.
//
//  **It works at a fixed scale.** The fill runs on a region resampled to a
//  constant working size regardless of the image's resolution, for the same
//  reason: synthesis at two scales produces two different results.
//
//  Reference: Barnes et al., "PatchMatch: A Randomized Correspondence
//  Algorithm for Structural Image Editing" (2009).
//

import Foundation

enum ContentAwareFill {

    /// An RGB image as interleaved floats, 0…1.
    struct Buffer {
        var pixels: [Float]
        let width: Int
        let height: Int

        init(pixels: [Float], width: Int, height: Int) {
            self.pixels = pixels
            self.width = width
            self.height = height
        }

        @inline(__always)
        func index(_ x: Int, _ y: Int) -> Int { (y * width + x) * 3 }
    }

    /// Patch radius; patches are (2r+1) square. Seven pixels across is the
    /// usual choice — large enough to carry a texture, small enough that a
    /// curved edge still looks curved rather than faceted.
    static let patchRadius = 3

    /// Fills every masked pixel by synthesis, coarse to fine.
    ///
    /// **Why a pyramid.** PatchMatch scores a candidate by how well it agrees
    /// with the known pixels inside the patch, so a patch with no known
    /// pixels has nothing to say. At full scale a blemish is far wider than
    /// a 7px patch — for a typical spot about **77% of the hole** sits in
    /// patches that are entirely hole — and every one of those pixels keeps
    /// whatever the initial guess was. The initial guess is the boundary
    /// colour propagated inward, so the result is the surrounding edges
    /// stretched to a point in the middle. Which is exactly what it looked
    /// like.
    ///
    /// Shrinking the image until the hole is comparable to the patch fixes
    /// that at the root: every patch has context, the hole fills with real
    /// content, and each finer level starts from a filled-in version of
    /// itself rather than from a smear.
    ///
    /// Returns false when there is nothing to do or nowhere valid to sample
    /// from, leaving the buffer untouched — a caller that cannot fill should
    /// clone rather than paint guesswork over the picture.
    @discardableResult
    static func fill(_ buffer: inout Buffer,
                     mask: [Bool],
                     seed: UInt64,
                     iterations: Int = 5) -> Bool {
        let width = buffer.width, height = buffer.height
        guard mask.count == width * height else { return false }
        let holeCount = mask.lazy.filter { $0 }.count
        guard holeCount > 0, holeCount < (width * height) / 2 else { return false }
        guard width > patchRadius * 4, height > patchRadius * 4 else { return false }

        // Coarsest level first: keep halving while the hole is still wide
        // relative to a patch and there is still an image worth working on.
        var images = [buffer]
        var masks = [mask]
        while holeRadius(of: masks[masks.count - 1],
                         width: images[images.count - 1].width,
                         height: images[images.count - 1].height) > Float(patchRadius) * 1.5,
              images[images.count - 1].width > patchRadius * 8,
              images.count < 6 {
            guard let (smallImage, smallMask) = halve(images[images.count - 1],
                                                      mask: masks[masks.count - 1]) else { break }
            images.append(smallImage)
            masks.append(smallMask)
        }

        var random = Xorshift(seed: seed == 0 ? 0x9E3779B97F4A7C15 : seed)
        var filled: Buffer?

        for level in stride(from: images.count - 1, through: 0, by: -1) {
            var current = images[level]
            let levelMask = masks[level]

            if let coarser = filled {
                // Start from the level above's answer, not from a smear.
                upsample(coarser, into: &current, mask: levelMask)
            } else {
                seedHole(&current, mask: levelMask,
                         targets: levelMask.indices.filter { levelMask[$0] })
            }

            guard synthesise(&current, mask: levelMask,
                             iterations: iterations, random: &random) else {
                // Too small or too little context at this level; carry the
                // upsampled estimate down rather than abandoning the fill.
                filled = current
                continue
            }
            filled = current
        }

        guard let result = filled, result.width == width, result.height == height else { return false }
        buffer = result
        return true
    }

    /// Radius of a circle with the same area as the hole — a stand-in for
    /// "how wide is this thing", which is what decides how far to shrink.
    private static func holeRadius(of mask: [Bool], width: Int, height: Int) -> Float {
        let count = Float(mask.lazy.filter { $0 }.count)
        guard count > 0 else { return 0 }
        return (count / .pi).squareRoot()
    }

    /// Half-size copy of an image and its mask.
    ///
    /// A destination pixel is hole if *any* of its four sources was: shrinking
    /// must not quietly reveal parts of the blemish at a coarser level, which
    /// would then be sampled as though they were good pixels.
    private static func halve(_ image: Buffer, mask: [Bool]) -> (Buffer, [Bool])? {
        let width = image.width / 2, height = image.height / 2
        guard width >= patchRadius * 2 + 1, height >= patchRadius * 2 + 1 else { return nil }

        var pixels = [Float](repeating: 0, count: width * height * 3)
        var smallMask = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                var total = SIMD3<Float>(repeating: 0)
                var isHole = false
                for dy in 0..<2 {
                    for dx in 0..<2 {
                        let sx = min(x * 2 + dx, image.width - 1)
                        let sy = min(y * 2 + dy, image.height - 1)
                        let o = image.index(sx, sy)
                        total += SIMD3(image.pixels[o], image.pixels[o + 1], image.pixels[o + 2])
                        if mask[sy * image.width + sx] { isHole = true }
                    }
                }
                let mean = total / 4
                let d = (y * width + x) * 3
                pixels[d] = mean.x; pixels[d + 1] = mean.y; pixels[d + 2] = mean.z
                smallMask[y * width + x] = isHole
            }
        }
        return (Buffer(pixels: pixels, width: width, height: height), smallMask)
    }

    /// Writes a coarser level's hole content into this one, nearest-neighbour.
    ///
    /// Only the hole is copied up: the known pixels here are the real thing
    /// and must not be replaced by a blurred version of themselves.
    private static func upsample(_ coarse: Buffer, into fine: inout Buffer, mask: [Bool]) {
        for y in 0..<fine.height {
            for x in 0..<fine.width where mask[y * fine.width + x] {
                let sx = min(x * coarse.width / fine.width, coarse.width - 1)
                let sy = min(y * coarse.height / fine.height, coarse.height - 1)
                let o = coarse.index(sx, sy)
                let d = fine.index(x, y)
                fine.pixels[d] = coarse.pixels[o]
                fine.pixels[d + 1] = coarse.pixels[o + 1]
                fine.pixels[d + 2] = coarse.pixels[o + 2]
            }
        }
    }

    /// The search-and-vote loop for one level.
    private static func synthesise(_ buffer: inout Buffer,
                                   mask: [Bool],
                                   iterations: Int,
                                   random: inout Xorshift) -> Bool {
        let width = buffer.width, height = buffer.height

        // A patch may be *sampled from* only if every pixel in it is known.
        // Sampling a patch that overlaps the hole feeds the hole's own
        // guesswork back in, and the fill converges on a smear.
        var canSource = [Bool](repeating: false, count: width * height)
        for y in patchRadius..<(height - patchRadius) {
            for x in patchRadius..<(width - patchRadius) {
                var clean = true
                loop: for dy in -patchRadius...patchRadius {
                    for dx in -patchRadius...patchRadius where mask[(y + dy) * width + x + dx] {
                        clean = false
                        break loop
                    }
                }
                canSource[y * width + x] = clean
            }
        }
        let sources = (0..<(width * height)).filter { canSource[$0] }
        guard sources.count > 16 else { return false }

        let targets = (0..<(width * height)).filter { mask[$0] }
        var patchCentres: Set<Int> = []
        for target in targets {
            let tx = target % width, ty = target / width
            for dy in -patchRadius...patchRadius {
                for dx in -patchRadius...patchRadius {
                    let x = tx + dx, y = ty + dy
                    guard x >= patchRadius, x < width - patchRadius,
                          y >= patchRadius, y < height - patchRadius else { continue }
                    patchCentres.insert(y * width + x)
                }
            }
        }
        let centres = patchCentres.sorted()
        guard !centres.isEmpty else { return false }

        var nnf = [Int](repeating: 0, count: width * height)
        for centre in centres {
            nnf[centre] = sources[Int(random.next() % UInt64(sources.count))]
        }

        for iteration in 0..<max(iterations, 1) {
            search(&nnf, buffer: buffer, centres: centres, sources: sources,
                   mask: mask, forward: iteration % 2 == 0, random: &random)
            vote(&buffer, nnf: nnf, mask: mask, targets: targets, centres: centres)
        }
        return true
    }

    // MARK: - Steps

    /// A starting guess: push the surrounding colour inward.
    ///
    /// PatchMatch compares candidate patches against whatever is currently
    /// in the hole, so the hole cannot start as nothing. Inward propagation
    /// from the boundary costs almost nothing and starts the search from
    /// roughly the right colours, which is worth several iterations.
    private static func seedHole(_ buffer: inout Buffer, mask: [Bool], targets: [Int]) {
        let width = buffer.width, height = buffer.height
        var known = mask.map { !$0 }
        var remaining = targets

        while !remaining.isEmpty {
            var filledThisPass: [Int] = []
            var stillMissing: [Int] = []

            for index in remaining {
                let x = index % width, y = index / width
                var total = SIMD3<Float>(repeating: 0)
                var count: Float = 0
                for dy in -1...1 {
                    for dx in -1...1 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height,
                              known[ny * width + nx] else { continue }
                        let o = buffer.index(nx, ny)
                        total += SIMD3(buffer.pixels[o], buffer.pixels[o + 1], buffer.pixels[o + 2])
                        count += 1
                    }
                }
                if count > 0 {
                    let mean = total / count
                    let o = buffer.index(x, y)
                    buffer.pixels[o] = mean.x
                    buffer.pixels[o + 1] = mean.y
                    buffer.pixels[o + 2] = mean.z
                    filledThisPass.append(index)
                } else {
                    stillMissing.append(index)
                }
            }
            // Nothing reachable this pass means the rest is enclosed by more
            // hole; without this the loop never ends.
            guard !filledThisPass.isEmpty else { break }
            for index in filledThisPass { known[index] = true }
            remaining = stillMissing
        }
    }

    /// One PatchMatch pass: propagate good offsets to neighbours, then try
    /// random candidates at shrinking radii.
    private static func search(_ nnf: inout [Int],
                               buffer: Buffer,
                               centres: [Int],
                               sources: [Int],
                               mask: [Bool],
                               forward: Bool,
                               random: inout Xorshift) {
        let width = buffer.width
        let order = forward ? centres : centres.reversed().map { $0 }
        let step = forward ? -1 : 1

        for centre in order {
            var best = nnf[centre]
            var bestCost = distance(buffer, mask: mask, target: centre, source: best)

            // Propagation: a patch's neighbour usually copies from next door
            // to wherever this one should.
            for delta in [step, step * width] {
                let neighbour = centre + delta
                guard neighbour >= 0, neighbour < nnf.count else { continue }
                let candidate = nnf[neighbour] - delta
                guard candidate >= 0, candidate < nnf.count else { continue }
                guard isInterior(candidate, width: width, height: buffer.height) else { continue }
                let cost = distance(buffer, mask: mask, target: centre, source: candidate)
                if cost < bestCost { bestCost = cost; best = candidate }
            }

            // Random search, halving the radius each time — the cheap way
            // out of a local minimum that propagation alone settles into.
            var radius = max(buffer.width, buffer.height)
            while radius > 1 {
                let bx = best % width, by = best / width
                let span = UInt64(radius * 2 + 1)
                let x = bx - radius + Int(random.next() % span)
                let y = by - radius + Int(random.next() % span)
                if isInterior(y * width + x, width: width, height: buffer.height),
                   x >= 0, x < width, y >= 0, y < buffer.height {
                    let candidate = y * width + x
                    let cost = distance(buffer, mask: mask, target: centre, source: candidate)
                    if cost < bestCost { bestCost = cost; best = candidate }
                }
                radius /= 2
            }
            nnf[centre] = best
        }
    }

    /// Each hole pixel becomes the average of every patch that covers it.
    ///
    /// Averaging rather than taking one patch is what stops the seams: a
    /// pixel near a patch boundary is pulled toward agreement with its
    /// neighbours instead of jumping between two sources.
    private static func vote(_ buffer: inout Buffer,
                             nnf: [Int],
                             mask: [Bool],
                             targets: [Int],
                             centres: [Int]) {
        let width = buffer.width
        var accumulated = [Float](repeating: 0, count: buffer.pixels.count)
        var weights = [Float](repeating: 0, count: mask.count)

        // Weighted by agreement rather than uniformly. Averaging every
        // overlapping patch equally lets a handful of poor matches drag a
        // well-matched pixel toward the mean, which is the other half of why
        // the result came out blurred.
        let costs = centres.map { distance(buffer, mask: mask, target: $0, source: nnf[$0]) }
        let typical = max(costs.filter { $0 < .greatestFiniteMagnitude / 4 }.min() ?? 0.0001, 0.0001)

        for (position, centre) in centres.enumerated() {
            let weight = 1 / (1 + costs[position] / (typical * 4))
            let source = nnf[centre]
            let cx = centre % width, cy = centre / width
            let sx = source % width, sy = source / width
            for dy in -patchRadius...patchRadius {
                for dx in -patchRadius...patchRadius {
                    let tx = cx + dx, ty = cy + dy
                    guard tx >= 0, tx < width, ty >= 0, ty < buffer.height else { continue }
                    let target = ty * width + tx
                    guard mask[target] else { continue }
                    let o = buffer.index(sx + dx, sy + dy)
                    let t = target * 3
                    accumulated[t] += buffer.pixels[o] * weight
                    accumulated[t + 1] += buffer.pixels[o + 1] * weight
                    accumulated[t + 2] += buffer.pixels[o + 2] * weight
                    weights[target] += weight
                }
            }
        }

        for target in targets where weights[target] > 0 {
            let t = target * 3
            let weight = weights[target]
            buffer.pixels[t] = accumulated[t] / weight
            buffer.pixels[t + 1] = accumulated[t + 1] / weight
            buffer.pixels[t + 2] = accumulated[t + 2] / weight
        }
    }

    // MARK: - Helpers

    @inline(__always)
    private static func isInterior(_ index: Int, width: Int, height: Int) -> Bool {
        guard index >= 0, index < width * height else { return false }
        let x = index % width, y = index / width
        return x >= patchRadius && x < width - patchRadius
            && y >= patchRadius && y < height - patchRadius
    }

    /// Mean squared difference between two patches, counting only the
    /// target pixels that are actually known.
    ///
    /// Counting the hole's own contents would be scoring candidates against
    /// the seed fill — a grey blob — so every patch that looked grey would
    /// win and the result converged on the blur it started from. Judging a
    /// candidate purely on how well it agrees with the *real* pixels around
    /// the hole is what lets a stripe or an edge come back.
    ///
    /// Normalized by the count so patches with different amounts of known
    /// context stay comparable.
    @inline(__always)
    private static func distance(_ buffer: Buffer, mask: [Bool],
                                 target: Int, source: Int) -> Float {
        let width = buffer.width
        let tx = target % width, ty = target / width
        let sx = source % width, sy = source / width
        var total: Float = 0
        var count: Float = 0
        for dy in -patchRadius...patchRadius {
            for dx in -patchRadius...patchRadius {
                let t = (ty + dy) * width + tx + dx
                guard !mask[t] else { continue }
                let a = t * 3
                let b = buffer.index(sx + dx, sy + dy)
                let dr = buffer.pixels[a] - buffer.pixels[b]
                let dg = buffer.pixels[a + 1] - buffer.pixels[b + 1]
                let db = buffer.pixels[a + 2] - buffer.pixels[b + 2]
                total += dr * dr + dg * dg + db * db
                count += 3
            }
        }
        // Wholly inside the hole: nothing known to judge against, so this
        // patch contributes no preference and relies on its neighbours'
        // propagated offsets.
        guard count > 0 else { return .greatestFiniteMagnitude / 2 }
        return total / count
    }

    /// A small deterministic generator.
    ///
    /// `SystemRandomNumberGenerator` would make the repair different on
    /// every render — the preview and the saved file would not match, and
    /// neither would two opens of the same recipe.
    struct Xorshift {
        private var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }
}
