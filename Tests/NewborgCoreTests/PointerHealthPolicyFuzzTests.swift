import Foundation
import XCTest
@testable import NewborgCore

@MainActor
final class PointerHealthPolicyFuzzTests: XCTestCase {
    func testFuzzPointerHealthPolicy() {
        let iterations = 200_000
        var rng = SeededRNG(seed: 0x9012_4E41_7401)
        var reinstallAsks = 0

        func randomSpecialOrFinite(_ rng: inout SeededRNG, allowNegative: Bool) -> TimeInterval {
            let bucket = rng.nextInt(upperBound: 100)
            switch bucket {
            case 0: return .nan
            case 1: return .infinity
            case 2: return -.infinity
            case 3: return 0.0
            case 4: return -0.0
            case 5: return .greatestFiniteMagnitude
            case 6: return -.greatestFiniteMagnitude
            case 7..<15:
                return allowNegative ? rng.nextDouble(in: -10.0...0.0) : rng.nextDouble(in: 0.0...2.0)
            case 15..<25:
                return rng.nextDouble(in: 0.0...PointerHealthPolicy.deliveryGrace * 2.0)
            case 25..<85:
                return rng.nextDouble(in: 0.0...10_000.0)
            default:
                return rng.nextDouble(in: 0.0...1e9)
            }
        }

        for i in 0..<iterations {
            let now: TimeInterval
            let installedAt: TimeInterval
            let systemSinceFlags: TimeInterval
            let ourLastFlags: TimeInterval?

            // Mix realistic correlated scenarios (75%) with wild adversarial / boundary inputs (25%).
            if rng.nextInt(upperBound: 100) < 75 {
                now = rng.nextDouble(in: 10.0...100_000.0)
                let age = rng.nextBool(probability: 0.25)
                    ? rng.nextDouble(in: 0.0...PointerHealthPolicy.deliveryGrace)
                    : rng.nextDouble(in: 0.0...5_000.0)
                installedAt = now - age

                let sinceBucket = rng.nextInt(upperBound: 10)
                switch sinceBucket {
                case 0: systemSinceFlags = rng.nextDouble(in: -5.0...0.0)
                case 1: systemSinceFlags = rng.nextDouble(in: 0.0...PointerHealthPolicy.deliveryGrace)
                case 2: systemSinceFlags = .greatestFiniteMagnitude
                case 3: systemSinceFlags = rng.nextBool() ? .nan : .infinity
                default: systemSinceFlags = rng.nextDouble(in: PointerHealthPolicy.deliveryGrace...max(PointerHealthPolicy.deliveryGrace + 0.1, age + 20.0))
                }

                if rng.nextBool(probability: 0.25) {
                    ourLastFlags = nil
                } else {
                    let offset = rng.nextDouble(in: -20.0...20.0)
                    let base = systemSinceFlags.isFinite ? (now - min(systemSinceFlags, 5_000.0)) : now
                    ourLastFlags = base + offset
                }
            } else {
                now = randomSpecialOrFinite(&rng, allowNegative: true)
                installedAt = randomSpecialOrFinite(&rng, allowNegative: true)
                systemSinceFlags = randomSpecialOrFinite(&rng, allowNegative: true)
                ourLastFlags = rng.nextBool(probability: 0.3) ? nil : randomSpecialOrFinite(&rng, allowNegative: true)
            }

            let result = PointerHealthPolicy.needsReinstall(
                now: now,
                ourLastFlags: ourLastFlags,
                systemSinceFlags: systemSinceFlags,
                installedAt: installedAt
            )
            if result != nil { reinstallAsks += 1 }

            // Only .deafFlags or nil is ever returned by needsReinstall.
            if let r = result, r != .deafFlags {
                XCTFail("iter \(i): unexpected reason \(r)")
                return
            }

            // Invariant 1: invalid / non-finite / sub-grace systemSinceFlags always yields nil.
            if !systemSinceFlags.isFinite || systemSinceFlags < PointerHealthPolicy.deliveryGrace {
                if result != nil {
                    XCTFail("iter \(i): expected nil for systemSinceFlags=\(systemSinceFlags), got \(String(describing: result))")
                    return
                }
                continue
            }

            // Invariant 2: NaN in any input yields nil (never traps, never asks).
            if now.isNaN || installedAt.isNaN || (ourLastFlags?.isNaN ?? false) {
                if result != nil {
                    XCTFail("iter \(i): expected nil for NaN input (now=\(now), installedAt=\(installedAt), ours=\(String(describing: ourLastFlags)))")
                    return
                }
                continue
            }

            // Invariant 3: within deliveryGrace after install (now - deliveryGrace <= installedAt),
            // never asks to reinstall for any finite now/installedAt/systemSinceFlags.
            if now.isFinite && installedAt.isFinite && (now - PointerHealthPolicy.deliveryGrace) <= installedAt {
                if result != nil {
                    XCTFail("iter \(i): asked to reinstall within grace after install (now=\(now), installedAt=\(installedAt), since=\(systemSinceFlags))")
                    return
                }
            }

            // Invariant 4: never asks when our last flags is at least as recent as the system's.
            if now.isFinite, let ours = ourLastFlags, ours.isFinite {
                let systemLast = now - systemSinceFlags
                if ours >= systemLast && result != nil {
                    XCTFail("iter \(i): asked to reinstall even though ours(\(ours)) >= systemLast(\(systemLast))")
                    return
                }
            }

            // Invariant 5: asks when system saw flags changes after install and beyond slack past our last flags.
            if now.isFinite && installedAt.isFinite {
                let systemLast = now - systemSinceFlags
                if systemLast.isFinite && systemLast > installedAt {
                    if let ours = ourLastFlags {
                        if ours.isFinite && systemLast > ours + PointerHealthPolicy.slack {
                            if result != .deafFlags {
                                XCTFail("iter \(i): expected .deafFlags (systemLast=\(systemLast), ours=\(ours), installedAt=\(installedAt))")
                                return
                            }
                        } else if ours.isFinite && systemLast <= ours + PointerHealthPolicy.slack {
                            if result != nil {
                                XCTFail("iter \(i): expected nil within slack (systemLast=\(systemLast), ours=\(ours))")
                                return
                            }
                        }
                    } else {
                        if result != .deafFlags {
                            XCTFail("iter \(i): expected .deafFlags when ourLastFlags is nil and systemLast(\(systemLast)) > installedAt(\(installedAt))")
                            return
                        }
                    }
                }
            }
        }

        print("FUZZ PointerHealthPolicy iterations=\(iterations) reinstallAsks=\(reinstallAsks)")
        XCTAssertGreaterThan(reinstallAsks, 0)
        XCTAssertLessThan(reinstallAsks, iterations)
    }

    func testBoundaryAndNonFiniteEdgeCases() {
        let grace = PointerHealthPolicy.deliveryGrace
        let slack = PointerHealthPolicy.slack

        // Exactly within grace after install: never reinstalls.
        XCTAssertNil(PointerHealthPolicy.needsReinstall(
            now: 100.0, ourLastFlags: nil, systemSinceFlags: grace, installedAt: 100.0 - grace
        ))
        // Strictly just past grace after install with nil ourLastFlags: asks to reinstall.
        XCTAssertEqual(PointerHealthPolicy.needsReinstall(
            now: 100.0, ourLastFlags: nil, systemSinceFlags: grace, installedAt: 100.0 - grace - 0.001
        ), .deafFlags)

        // Exactly at slack boundary (systemLast == ours + slack): healthy.
        XCTAssertNil(PointerHealthPolicy.needsReinstall(
            now: 100.0, ourLastFlags: 95.0, systemSinceFlags: 5.0 - slack, installedAt: 0.0
        ))
        // Strictly beyond slack: deaf.
        XCTAssertEqual(PointerHealthPolicy.needsReinstall(
            now: 100.0, ourLastFlags: 95.0, systemSinceFlags: 5.0 - slack - 0.01, installedAt: 0.0
        ), .deafFlags)

        // Non-finite inputs never trap.
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: .nan, ourLastFlags: 0, systemSinceFlags: 2, installedAt: 0))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: 100, ourLastFlags: .nan, systemSinceFlags: 2, installedAt: 0))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: 100, ourLastFlags: 0, systemSinceFlags: .nan, installedAt: 0))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: 100, ourLastFlags: 0, systemSinceFlags: 2, installedAt: .nan))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: 100, ourLastFlags: nil, systemSinceFlags: .infinity, installedAt: 0))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: 100, ourLastFlags: nil, systemSinceFlags: -.infinity, installedAt: 0))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: -.infinity, ourLastFlags: nil, systemSinceFlags: 2, installedAt: 0))
        XCTAssertNil(PointerHealthPolicy.needsReinstall(now: 100, ourLastFlags: .infinity, systemSinceFlags: 2, installedAt: 0))
        // Finite systemSince >= grace with now = +.infinity produces systemLast = +.infinity > floor -> .deafFlags (no trap).
        XCTAssertEqual(PointerHealthPolicy.needsReinstall(now: .infinity, ourLastFlags: 0, systemSinceFlags: 2, installedAt: 0), .deafFlags)
    }
}
