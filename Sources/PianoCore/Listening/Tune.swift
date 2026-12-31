import Foundation

/// A piece the teacher knows: a melody for the player, and a left hand it can play underneath. Times are in beats.
public struct Tune: Codable, Equatable, Identifiable, Sendable {
    public struct TuneNote: Codable, Equatable, Sendable {
        public var pitch: Int
        public var beat: Double
        public var length: Double
        /// Counted from 0. What the teacher says counts from 1.
        public var bar: Int
        public var loudness: Int
        public init(pitch: Int, beat: Double, length: Double, bar: Int, loudness: Int = 72) {
            self.pitch = pitch; self.beat = beat; self.length = length; self.bar = bar; self.loudness = loudness
        }
    }
    public var id: String
    public var name: String
    public var composer: String
    public var beatsPerBar: Double
    /// Key signature: sharps if positive, flats if negative.
    public var sharps: Int
    public var secondsPerBeat: Double
    public var melody: [TuneNote]
    public var leftHand: [TuneNote]
    public init(id: String, name: String, composer: String, beatsPerBar: Double, sharps: Int = 0, secondsPerBeat: Double, melody: [TuneNote], leftHand: [TuneNote] = []) {
        self.id = id; self.name = name; self.composer = composer; self.beatsPerBar = beatsPerBar; self.sharps = sharps
        self.secondsPerBeat = secondsPerBeat; self.melody = melody; self.leftHand = leftHand
    }
    public var barCount: Int { ((melody + leftHand).map(\.bar).max() ?? -1) + 1 }
}
