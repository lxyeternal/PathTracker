import CoreLocation
import Foundation
import MapKit
import Metal
import simd
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import RecordPath

/// The replay worked out beforehand: where the traveller is, how it turns and where the map looks from.
struct ReplayPlanTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A line through these corners, minutes from the start of the day, a fix every so often along it.
    private func line(_ mode: MovementMode, _ corners: [(Double, Double)], from: Double, to: Double, fixes: Int = 24) -> ReplayPlan.Recorded {
        var coordinates: [CLLocationCoordinate2D] = [], times: [Date] = []
        for (index, pair) in zip(corners, corners.dropFirst()).enumerated() {
            for step in 0..<fixes {
                let share = Double(step) / Double(fixes)
                coordinates.append(.init(latitude: pair.0.0 + (pair.1.0 - pair.0.0) * share, longitude: pair.0.1 + (pair.1.1 - pair.0.1) * share))
                times.append(base.addingTimeInterval(60 * (from + (to - from) * (Double(index) + share) / Double(corners.count - 1))))
            }
        }
        coordinates.append(.init(latitude: corners.last!.0, longitude: corners.last!.1))
        times.append(base.addingTimeInterval(60 * to))
        return .init(mode: mode, coordinates: coordinates, times: times)
    }

    /// Round the block on foot, across town by car and by metro, and back on foot.
    private var day: [ReplayPlan.Recorded] {
        [line(.walking, [(31.2200, 121.4400), (31.2200, 121.4440), (31.2230, 121.4440), (31.2230, 121.4400), (31.2205, 121.4400)], from: 480, to: 500),
         line(.automotive, [(31.2205, 121.4400), (31.2205, 121.4700), (31.2500, 121.4700)], from: 505, to: 530),
         line(.subway, [(31.2502, 121.4702), (31.2300, 121.4900), (31.2000, 121.4500)], from: 600, to: 625),
         line(.walking, [(31.2000, 121.4500), (31.2000, 121.4460), (31.2025, 121.4460)], from: 626, to: 640)]
    }

    private func steps(_ plan: ReplayPlan) -> [ReplayPlan.Moment] { (0...Int((plan.duration * 60).rounded(.down))).map { plan.moment(at: Double($0) / 60) } }
    /// Points on the screen to a point of the map, seen from where that moment is.
    private func scale(_ moment: ReplayPlan.Moment) -> Double { ReplayPlan.lens * ReplayPlan.metres(at: moment.place.y) / exp(moment.height) }

    @Test func aWalkCarriesOnOverASeamAndTheHoursBetweenAreSkipped() throws {
        let morning = line(.walking, [(31.22, 121.44), (31.22, 121.444)], from: 0, to: 10), on = line(.walking, [(31.22, 121.444), (31.223, 121.444)], from: 10, to: 20)
        let evening = line(.walking, [(31.223, 121.444), (31.22, 121.44)], from: 600, to: 615)
        let plan = try #require(ReplayPlan([evening, morning, on]))
        #expect(plan.legs.count == 2)
        let steps = steps(plan)
        #expect(steps.first.map { abs($0.clock - base.timeIntervalSinceReferenceDate) < 1 } == true)
        #expect(steps.last.map { abs($0.clock - base.timeIntervalSinceReferenceDate - 615 * 60) < 1 } == true)
        // Ten hours at home are over in less than a second.
        let still = steps.count { $0.clock > plan.legs[0].times.last! + 1 && $0.clock < plan.legs[1].times.first! - 1 }
        #expect(Double(still) / 60 < 1)
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.clock <= $1.clock + 0.001 })
    }

    @Test func thePartsOfOneJourneyAreOneLeg() throws {
        // Kept in pieces that share the point they meet at, whose times were rounded each its own way.
        let whole = line(.automotive, [(31.22, 121.44), (31.22, 121.60)], from: 0, to: 40, fixes: 8)
        func piece(_ range: ClosedRange<Int>, late: Double) -> ReplayPlan.Recorded {
            .init(mode: .automotive, coordinates: Array(whole.coordinates[range]), times: whole.times[range].map { $0.addingTimeInterval(late) })
        }
        let plan = try #require(ReplayPlan([piece(0...3, late: 0.3), piece(3...5, late: -0.2), piece(5...8, late: 0)]))
        #expect(plan.legs.count == 1 && plan.aside.isEmpty)
        #expect(!steps(plan).dropLast(31).contains { $0.rests })
        // One that began while another was still going carries on from where it was when that ended.
        let watch = line(.automotive, [(31.22, 121.50), (31.22, 121.70)], from: 15, to: 65, fixes: 1)
        let both = try #require(ReplayPlan([whole, watch]))
        #expect(both.legs.count == 1 && both.aside.isEmpty)
        #expect(zip(both.legs[0].way, both.legs[0].way.dropFirst()).allSatisfy { $0.x <= $1.x + 0.001 })
    }

    @Test func whatAWatchRecordedMeanwhileIsLeftAside() throws {
        let phone = line(.walking, [(31.22, 121.44), (31.22, 121.45)], from: 0, to: 20), watch = line(.walking, [(31.2202, 121.442), (31.2202, 121.446)], from: 4, to: 12)
        let plan = try #require(ReplayPlan([phone, watch]))
        #expect(plan.legs.count == 1)
        #expect(plan.aside.map(\.after) == [1])
        #expect(ReplayPlan([]) == nil)
        #expect(ReplayPlan([.init(mode: .walking, coordinates: [.init(latitude: 1, longitude: 1)], times: [base])]) == nil)
    }

    @Test func itEndsWhereTheRouteDoesAndNothingJumpsOnTheWay() throws {
        let plan = try #require(ReplayPlan(day)), steps = steps(plan)
        for (moment, corner) in [(steps.first!, day.first!.coordinates.first!), (steps.last!, day.last!.coordinates.last!)] {
            let point = MKMapPoint(corner)
            #expect(simd_distance(moment.place, SIMD2(point.x, point.y)) * scale(moment) < 1)
        }
        for (a, b) in zip(steps, steps.dropFirst()) {
            // A sixtieth of a second: no more than a few points on the screen, a few degrees, a hair higher or lower.
            #expect(simd_distance(a.place, b.place) * scale(b) < 6)
            #expect(simd_distance(a.centre, b.centre) * scale(b) < 6)
            #expect(abs(a.height - b.height) < 0.06)
            #expect(b.presence < 0.5 || abs((b.facing - a.facing).remainder(dividingBy: 360)) < 14)
        }
    }

    @Test func theTravellerFacesTheWayItGoes() throws {
        let plan = try #require(ReplayPlan(day)), steps = steps(plan)
        var off: [Double] = []
        for (a, b) in zip(steps, steps.dropFirst()) where a.leg == b.leg && !b.rests {
            let way = b.place - a.place
            guard simd_length(way) * scale(b) > 0.8 else { continue }
            off.append(abs((b.facing - atan2(way.x, -way.y) * 180 / .pi).remainder(dividingBy: 360)))
        }
        #expect(off.count > 300)
        // It turns a little before the corner and is round a little after; along a street it looks straight ahead.
        #expect(off.allSatisfy { $0 < 50 })
        #expect(Double(off.count { $0 < 4 }) > 0.7 * Double(off.count))
    }

    @Test func itStaysNearTheMiddleOfTheMapAndDoesNotRush() throws {
        let plan = try #require(ReplayPlan(day)), steps = steps(plan)
        #expect(steps.allSatisfy { simd_distance($0.centre, $0.place) * scale($0) < 44 })
        for (a, b) in zip(steps, steps.dropFirst()) where !b.rests && a.leg == b.leg {
            let speed = simd_distance(a.place, b.place) * scale(b) * 60
            #expect(speed < (plan.legs[b.leg].mode == .walking ? 150 : 280))
        }
    }

    @Test func itsStepsGoByTheGroundItCovers() throws {
        let plan = try #require(ReplayPlan(day)), steps = steps(plan)
        for leg in plan.legs.indices where plan.legs[leg].mode == .walking {
            let walk = steps.filter { $0.leg == leg && !$0.rests }
            let ground = zip(walk, walk.dropFirst()).reduce(0) { $0 + simd_distance($1.0.place, $1.1.place) * scale($1.1) }
            let strides = walk.last!.phase - walk.first!.phase
            // The figure's own stride is some 45 points long; it doesn't skate over many more, nor walk on the spot.
            #expect((40...75).contains(ground / strides))
        }
        // Arrived, it stands.
        #expect(steps.last!.gait < 0.05)
        #expect(steps.allSatisfy { (0...1).contains($0.gait) && (0...1).contains($0.presence) && abs($0.bank) <= 1 })
    }

    @Test func aLongFlightLeavesTheWalkBeforeItTimeToBeSeen() throws {
        let plan = try #require(ReplayPlan([line(.walking, [(31.14, 121.80), (31.15, 121.80)], from: 0, to: 15),
                                            line(.flying, [(31.15, 121.80), (48.99, 2.55)], from: 30, to: 760),
                                            line(.walking, [(48.99, 2.55), (48.99, 2.56)], from: 800, to: 812)]))
        let steps = steps(plan)
        func seconds(_ leg: Int) -> Double { Double(steps.count { $0.leg == leg && !$0.rests }) / 60 }
        #expect(seconds(0) > 2 && seconds(2) > 2)
        #expect(seconds(1) > 4 && seconds(1) < 10)
        #expect(plan.duration < 40)
        // It climbs from the airport and comes down again: the streets at either end are seen from low down.
        #expect(steps.first { $0.leg == 1 }!.height < log(20_000))
        #expect(steps.contains { $0.leg == 1 && $0.height > log(5_000_000) })
    }

    @Test func whenItIsSeenFromFarUpIsKnownBeforehand() throws {
        let plan = try #require(ReplayPlan([line(.walking, [(31.14, 121.80), (31.15, 121.80)], from: 0, to: 15),
                                            line(.flying, [(31.15, 121.80), (48.99, 2.55)], from: 30, to: 760),
                                            line(.walking, [(48.99, 2.55), (48.99, 2.56)], from: 800, to: 812)]))
        let steps = steps(plan), high = try #require(plan.highs.first), foot = plan.moment(at: high.lowerBound), end = plan.moment(at: high.upperBound - 1)
        #expect(plan.highs.count == 1)
        // From the airport's streets, where the climb begins, until it is down at the other end's.
        #expect(foot.height < log(20_000) && end.height < log(20_000))
        #expect(foot.leg <= 1 && end.leg >= 1)
        for (index, moment) in steps.enumerated() where !high.contains(Double(index) / 60) { #expect(moment.height <= ReplayPlan.high) }
        // Once up, nothing of it counts as going up lower down.
        #expect(plan.rises.allSatisfy { !$0.overlaps(high) })

        // Across town it never goes so high; over to another city it does, with nobody along.
        #expect(try #require(ReplayPlan(day)).highs.isEmpty)
        let over = try #require(ReplayPlan([line(.walking, [(31.22, 121.44), (31.22, 121.446)], from: 0, to: 10), line(.walking, [(22.28, 114.15), (22.28, 114.156)], from: 900, to: 910)]))
        #expect(over.highs.count == 1)
    }

    @Test func whereItGoesUpToFollowADriveIsKnownToo() throws {
        let plan = try #require(ReplayPlan(day)), steps = steps(plan)
        // From the walk to the drive, and on to the metro; not down to the walk after that.
        #expect(plan.rises.count == 2)
        for rise in plan.rises {
            #expect(plan.moment(at: rise.upperBound - 1).height - plan.moment(at: rise.lowerBound).height > log(1.25))
            #expect(plan.moment(at: rise.upperBound).leg < 3)
        }
        #expect(zip(plan.rises, plan.rises.dropFirst()).allSatisfy { $0.lowerBound < $1.lowerBound })
        // Anywhere else it is no higher than a little while before.
        for (index, moment) in steps.enumerated().dropFirst(6) where !plan.rises.contains(where: { $0.contains(Double(index) / 60) }) {
            #expect(moment.height - steps[index - 6].height < log(1.25))
        }
    }

    @Test func itNeverLooksBeyondTheEndsOfTheWorld() throws {
        // Over the Arctic, where the flat map is drawn four times as large as at the equator and more.
        for corners in [[(31.15, 121.80), (72, 95), (78, 40), (60.2, 24.9)], [(64.8, -147.7), (82, -100), (78.2, 15.5)], [(-33.4, -70.8), (-72, -120), (-36.8, 174.8)]] {
            let plan = try #require(ReplayPlan([line(.flying, corners, from: 0, to: 700)]))
            for moment in steps(plan) {
                let half = tan(.pi / 12) * exp(moment.height) / ReplayPlan.metres(at: moment.place.y)
                #expect(2 * half < ReplayPlan.tallest)
                #expect(moment.centre.y - half > -1 && moment.centre.y + half < ReplayPlan.world + 1)
            }
            // The plane itself stays on the screen of a phone, which has 844 points from top to bottom or more.
            #expect(steps(plan).allSatisfy { abs($0.centre.y - $0.place.y) * scale($0) < 300 })
        }
    }

    @Test func overTheDateLineItGoesTheShortWay() throws {
        let plan = try #require(ReplayPlan([.init(mode: .flying, coordinates: [.init(latitude: 35.5, longitude: 139.8), .init(latitude: 40, longitude: 179), .init(latitude: 40, longitude: -179),
                                                                               .init(latitude: 37.6, longitude: -122.4)],
                                                  times: [0, 16_000, 17_000, 34_000].map(base.addingTimeInterval))]))
        let xs = plan.legs[0].way.map(\.x)
        #expect(xs.max()! - xs.min()! < ReplayPlan.world * 0.3)
        for moment in steps(plan) { #expect(abs(CLLocationCoordinate2D(sheet: moment.place).longitude) <= 180) }
        #expect(abs(CLLocationCoordinate2D(sheet: steps(plan).last!.place).longitude + 122.4) < 0.01)
    }

    @Test func somewhereFarOffIsFlownOverTo() throws {
        let plan = try #require(ReplayPlan([line(.walking, [(31.22, 121.44), (31.22, 121.446)], from: 0, to: 10), line(.walking, [(22.28, 114.15), (22.28, 114.156)], from: 900, to: 910)]))
        let steps = steps(plan), over = steps.filter { $0.rests && $0.leg <= 1 }, highest = over.map(\.height).max()!
        // High enough on the way to see both ends, and nobody on the map meanwhile.
        #expect(highest > log(1_500_000))
        #expect(over.filter { $0.height > log(20_000) }.allSatisfy { $0.presence < 0.01 })
        for (a, b) in zip(steps, steps.dropFirst()) { #expect(simd_distance(a.centre, b.centre) * scale(b) < 40) }
    }

    @Test func aLegIsHandedToTheMapAsItsTravellerArrives() throws {
        let plan = try #require(ReplayPlan(day)), steps = steps(plan)
        var before = 0
        for (index, moment) in steps.enumerated() {
            let done = plan.done(at: Double(index) / 60)
            #expect(done >= before && done >= moment.leg && done <= moment.leg + 1)
            // Nobody stands at the end of a leg without the map having been given its line.
            if moment.rests, moment.reach > 0 { #expect(done == moment.leg + 1) }
            before = done
        }
        #expect(before == plan.legs.count)
    }

    @Test func cornersAreRoundedAndTheEndsStay() {
        let corner = [SIMD2(0.0, 0.0), SIMD2(100, 0), SIMD2(100, 100)]
        let (way, times) = ReplayPlan.rounded(corner, [0, 50, 100], step: 1, corner: 8, clock: 20)
        #expect(simd_distance(way.first!, corner[0]) < 0.01 && simd_distance(way.last!, corner[2]) < 0.01)
        #expect(abs(times.first!) < 0.01 && abs(times.last! - 100) < 0.01)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 <= $1 })
        // Never off the line by more than a rounded corner is, nor turning by more than a little at a time.
        #expect(way.allSatisfy { min(abs($0.y), abs($0.x - 100)) < 6 })
        let turns = zip(way, zip(way.dropFirst(), way.dropFirst(2))).map { a, next in acos(min(1, simd_dot(simd_normalize(next.0 - a), simd_normalize(next.1 - next.0)))) * 180 / .pi }
        #expect(turns.max()! < 10)
    }

    @Test func aLineIsDrawnWithoutThePointsItCanDoWithout() {
        let line = (0...400).map { SIMD2(Double($0), 40 * sin(Double($0) / 40)) }, thin = ReplayPlan.thinned(line, within: 0.5)
        #expect(thin.count < 60 && thin.first == line.first && thin.last == line.last)
        for point in line {
            let off = zip(thin, thin.dropFirst()).map { a, b in simd_distance(point, a + (b - a) * min(max(simd_dot(point - a, b - a) / simd_length_squared(b - a), 0), 1)) }.min()!
            #expect(off <= 0.5)
        }
    }
}

@MainActor
struct RouteReplayTests {
    private func chunk(_ mode: MovementMode, from: Double, at latitude: Double) -> TrackChunk {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000 + from)
        return TrackChunk(points: (0...30).map { TrackPoint(latitude: latitude, longitude: 103.8 + Double($0) * 0.0003, altitude: 0, speed: 1.4, accuracy: 5, timestamp: start.addingTimeInterval(Double($0) * 20)) },
                          mode: mode, tripID: nil)
    }

    @Test func itPlaysFromAPlanAndIsGoneOnceStopped() async throws {
        let replay = RouteReplay()
        #expect(!replay.hasRoute)
        await replay.load([chunk(.walking, from: 0, at: 1.30), chunk(.automotive, from: 900, at: 1.3002)], stays: [])
        let plan = try #require(replay.plan)
        #expect(plan.legs.map(\.mode) == [.walking, .automotive])
        #expect(!replay.isShown && replay.place == nil)
        #expect(replay.mode(at: 0) == .walking && replay.mode(at: 1) == .automotive)

        replay.toggle()
        #expect(replay.isPlaying && replay.isUnderWay && replay.isLit && replay.isShown)
        replay.toggle()
        #expect(!replay.isPlaying && replay.isUnderWay)

        // Dragged along its bar it waits there; at either end the whole route shows.
        replay.seek(to: 0.8)
        #expect(!replay.isPlaying && replay.isUnderWay && replay.done == 1)
        #expect(replay.place.map { abs($0.latitude - 1.3002) < 0.0005 } == true)
        replay.seek(to: 1)
        #expect(!replay.isUnderWay && replay.place == nil && replay.isShown)
        replay.seek(to: 0)
        #expect(!replay.isShown)

        // The user takes the map: it stays put, and the map draws the present leg's line itself.
        replay.seek(to: 0.8)
        replay.letGo()
        replay.seek(to: 0.85)
        #expect(replay.view == nil && replay.isUnderWay && replay.traced > 0)
        // On the leg before, no more of it is drawn than has been gone along.
        replay.seek(to: 0.1)
        #expect(replay.done == 0 && replay.traced == 0)
        // Played again, the map goes along again.
        replay.toggle()
        #expect(replay.isPlaying && replay.view != nil && replay.traced == 0)
        replay.stop()
        #expect(!replay.isShown && !replay.isLit && replay.place == nil && replay.progress == 0)
    }

    @Test func theMapSetsOffFromTheWholeRouteAndGoesBackToIt() async throws {
        let replay = RouteReplay()
        await replay.load([chunk(.walking, from: 0, at: 1.30), chunk(.automotive, from: 900, at: 1.3002)], stays: [])
        let here = CLLocationCoordinate2D(latitude: 1.3, longitude: 103.8045), middle = MKMapPoint(here)
        // Not seen from anywhere yet, it has nowhere to go back from.
        #expect(!replay.climbBack())
        replay.route = MKMapRect(x: middle.x - 40_000, y: middle.y - 40_000, width: 80_000, height: 80_000)
        replay.free = CGRect(x: 0, y: 60, width: 400, height: 600)

        // A street in another country: it begins with the whole route, not by rushing over there.
        replay.mapMoved(to: MapCamera(centerCoordinate: .init(latitude: 35, longitude: 135.7), distance: 3_000))
        replay.toggle()
        let whole = try #require(replay.view?.camera)
        #expect(whole.distance > 20_000 && abs(whole.centerCoordinate.latitude - here.latitude) < 0.01 && abs(whole.centerCoordinate.longitude - here.longitude) < 0.01)
        replay.stop()
        // From near by it comes from there.
        let near = MapCamera(centerCoordinate: .init(latitude: 1.301, longitude: 103.802), distance: 3_000)
        replay.mapMoved(to: near)
        replay.toggle()
        #expect(replay.view.map { abs($0.camera.distance - near.distance) < 1 } == true)
        replay.stop()

        // Back up it goes, but not once it is up there, nor from where the user has turned the map.
        #expect(replay.climbBack())
        replay.stop()
        replay.mapMoved(to: whole)
        #expect(!replay.climbBack())
        replay.mapMoved(to: MapCamera(centerCoordinate: here, distance: 3_000, heading: 40))
        #expect(!replay.climbBack())
    }
}

struct MapCoverTests {
    private func isBare(_ patches: [(CGRect, UIColor)], on ground: UIColor) -> Bool {
        Backdrop.isBare { whole in
            ground.setFill()
            UIRectFill(whole)
            for (patch, colour) in patches {
                colour.setFill()
                UIRectFill(CGRect(x: patch.minX * whole.width, y: patch.minY * whole.height, width: patch.width * whole.width, height: patch.height * whole.height))
            }
        }
    }

    @Test func bareGroundIsToldFromACity() {
        let sea = UIColor(red: 0.05, green: 0.15, blue: 0.38, alpha: 1), city = UIColor(red: 60 / 255, green: 66 / 255, blue: 78 / 255, alpha: 1)
        for bare in [UIColor(red: 43 / 255, green: 45 / 255, blue: 47 / 255, alpha: 1), UIColor(white: 81 / 255, alpha: 1)] {
            #expect(isBare([], on: bare))
            // A piece missing down one side, or in a corner.
            #expect(isBare([(CGRect(x: 0, y: 0, width: 0.5, height: 1), bare)], on: sea))
            #expect(isBare([(CGRect(x: 0.75, y: 0.75, width: 0.25, height: 0.25), bare)], on: city))
            // A grey roof here and there is not.
            #expect(!isBare(stride(from: 0.0, to: 1, by: 0.125).map { (CGRect(x: $0, y: $0, width: 1 / 24, height: 1 / 48), bare) }, on: city))
        }
        #expect(!isBare([], on: sea) && !isBare([], on: city) && !isBare([], on: .black))
    }

    @Test func whatIsInViewLiesRoundThePlaceLookedAt() {
        let screen = CGSize(width: 400, height: 860), middle = CGPoint(x: 200, y: 340), here = CLLocationCoordinate2D(latitude: 31.22, longitude: 121.44)
        for distance in [2_000.0, 5_000_000] {
            let camera = MapCamera(centerCoordinate: here, distance: distance), view = camera.view(on: screen, middle: middle), scale = camera.scale(on: screen)
            #expect(abs(view.width * scale - 400) < 0.01 && abs(view.height * scale - 860) < 0.01)
            #expect(abs((MKMapPoint(here).x - view.minX) * scale - 200) < 0.01 && abs((MKMapPoint(here).y - view.minY) * scale - 340) < 0.01)
            // From top to bottom it takes in 30 degrees.
            #expect(abs(view.height * ReplayPlan.metres(at: MKMapPoint(here).y) / distance - 2 * tan(.pi / 12)) < 0.001)
        }
    }
}

struct TravellerStageTests {
    @Test func everyFigureIsDrawnWholeWhicheverWayItGoes() throws {
        let stage = try #require(TravellerStage()), side = Int(TravellerStage.side)
        let sheet = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: TravellerStage.format, width: side, height: side, mipmapped: false)
        sheet.usage = .renderTarget
        sheet.storageMode = .shared
        let picture = try #require(stage.device.makeTexture(descriptor: sheet))
        for mode in MovementMode.allCases {
            for heading in stride(from: 0.0, to: 360, by: 45) {
                stage.show(TravellerPose(mode: mode, heading: heading))
                stage.draw(in: picture)?.waitUntilCompleted()
                var pixels = [UInt8](repeating: 0, count: side * side * 4)
                picture.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
                func strength(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * side + x) * 4 + 3] }
                #expect((0..<side * side).filter { pixels[$0 * 4 + 3] > 200 }.count > 60, "\(mode) going \(heading)° is there")
                // None of it, nor its shadow, runs into the edge of its picture.
                #expect((0..<side).allSatisfy { max(strength($0, 0), strength($0, side - 1), strength(0, $0), strength(side - 1, $0)) < 8 },
                        "\(mode) going \(heading)° is whole")
            }
        }
    }
}
