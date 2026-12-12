# The Music app's songs: public-domain melodies, written down as notes.
#
# A melody is a string of notes such as "E5:4 D#5:2 R:2": a name, an
# optional sharp (#) or flat (b), an octave, and after the colon a length
# in sixteenth notes (4 is a quarter note). R is a rest. A note without a
# length keeps the previous one. Bass lines are built from one chord root
# per bar.
module Songs
  LEAD = Instrument.new(Wave::SQUARE, 8, 120, 55, 90, 85)
  FLUTE = Instrument.new(Wave::SINE, 30, 200, 70, 140, 100)
  PIANO = Instrument.new(Wave::TRIANGLE, 4, 600, 15, 220, 100)
  ORGAN = Instrument.new(Wave::ORGAN, 12, 150, 75, 120, 80)
  BASS = Instrument.new(Wave::TRIANGLE, 6, 250, 50, 100, 75)
  STRINGS = Instrument.new(Wave::ORGAN, 60, 300, 80, 260, 60)
  SOFT_PIANO = Instrument.new(Wave::TRIANGLE, 10, 900, 35, 500, 80)
  PLUCK = Instrument.new(Wave::SQUARE, 3, 90, 25, 60, 70)

  NOTE_STEPS = { 'C' => 0, 'D' => 2, 'E' => 4, 'F' => 5, 'G' => 7, 'A' => 9, 'B' => 11 }.freeze

  def self.all
    @all ||= [ode_to_joy, greensleeves, fur_elise, minuet_in_g, twinkle,
              canon_in_d, gymnopedie, mountain_king]
  end

  # a Part from a melody string
  def self.melody(instrument, text)
    notes = []
    lengths = []
    length = 4
    text.split.each do |token|
      name, given_length = token.split(':')
      length = given_length.to_i if given_length
      notes << midi_note(name)
      lengths << length
    end
    Part.new(instrument, notes, lengths)
  end

  # "C#4" → 61; "R" → Part::REST
  def self.midi_note(name)
    return Part::REST if name == 'R'

    step = NOTE_STEPS.fetch(name[0])
    step += 1 if name.include?('#')
    step -= 1 if name[1] == 'b'
    octave = name[-1].to_i
    (12 * (octave + 1)) + step
  end

  # A bass that walks root, fifth and octave in quarter notes, one root per
  # bar of beats quarter notes; pickup_steps of rest come first.
  def self.bass(roots, beats, pickup_steps = 0)
    notes = []
    lengths = []
    if pickup_steps > 0
      notes << Part::REST
      lengths << pickup_steps
    end
    roots.split.each do |root|
      base = midi_note(root)
      beats.times do |beat|
        notes << (base + [0, 7, 12, 7][beat % 4])
        lengths << 4
      end
    end
    Part.new(BASS, notes, lengths)
  end

  def self.ode_to_joy
    first = 'E5:4 E5 F5 G5 G5 F5 E5 D5 C5 C5 D5 E5'
    melody = "#{first} E5:6 D5:2 D5:8 #{first} D5:6 C5:2 C5:8 " \
             'D5:4 D5 E5 C5 D5 E5:2 F5 E5:4 C5 D5 E5:2 F5 E5:4 D5 C5 D5 G4:8 ' \
             "#{first} D5:6 C5:2 C5:8"
    roots = 'C3 G2 C3 G2 C3 G2 C3 C3 G2 G2 G2 C3 C3 G2 C3 C3'
    Song.new('Ode to Joy', 'Ludwig van Beethoven', 120, [0xFFFF4F8B, 0xFFFF9F43],
             [melody(LEAD, melody), bass(roots, 4)])
  end

  def self.greensleeves
    verse = 'C5:8 D5:4 E5:6 F5:2 E5:4 D5:8 B4:4 G4:6 A4:2 B4:4'
    melody = "A4:4 #{verse} C5:8 A4:4 A4:6 G#4:2 A4:4 B4:8 G#4:4 E4:8 A4:4 " \
             "#{verse} C5:6 B4:2 A4:4 G#4:6 F#4:2 G#4:4 A4:12 " \
             'G5:12 G5:6 F#5:2 E5:4 D5:8 B4:4 G4:6 A4:2 B4:4 C5:8 A4:4 A4:6 G#4:2 A4:4 B4:8 G#4:4 E4:12 ' \
             'G5:12 G5:6 F#5:2 E5:4 D5:8 B4:4 G4:6 A4:2 B4:4 C5:6 B4:2 A4:4 G#4:6 F#4:2 G#4:4 A4:12'
    roots = 'A2 C3 G2 E2 A2 E2 E2 E2 A2 C3 G2 E2 A2 E2 A2 ' \
            'C3 C3 G2 E2 A2 E2 E2 E2 C3 C3 G2 E2 A2 E2 A2'
    Song.new('Greensleeves', 'Traditional', 100, [0xFF2BD9A4, 0xFF2563EB],
             [melody(FLUTE, melody), bass(roots, 3, 4)])
  end

  def self.fur_elise
    turn = 'E5:1 D#5 E5 D#5 E5 B4 D5 C5 A4:2 R:1 C4 E4 A4 B4:2 R:1 E4 G#4 B4 C5:2 R:1 E4'
    first_end = "#{turn} E5 D#5 E5 D#5 E5 B4 D5 C5 A4:2 R:1 C4 E4 A4 B4:2 R:1 E4 C5 B4 A4:2 R:1 B4 C5 D5"
    middle = 'E5:3 G4:1 F5 E5 D5:3 F4:1 E5 D5 C5:3 E4:1 D5 C5 B4:2 R:1 E4 E5 R:1 R:1 E5 E6 R:1 R:1 D#5 E5 R:1 R:1 D#5'
    second_end = "#{turn} E5 D#5 E5 D#5 E5 B4 D5 C5 A4:2 R:1 C4 E4 A4 B4:2 R:1 E4 C5 B4 A4:6"
    left_turn = 'R:2 R:6 A2:1 E3 A3 R:3 E2:1 E3 G#3 R:3 A2:1 E3 A3 R:3 R:6 A2:1 E3 A3 R:3 E2:1 E3 G#3 R:3'
    left = "#{left_turn} A2:1 E3 A3 R:3 " \
           'C3:1 G3 C4 R:3 G2:1 G3 B3 R:3 A2:1 E3 A3 R:3 E2:1 E3 E4 R:3 R:6 R:4 ' \
           "#{left_turn} A2:6"
    Song.new('Für Elise', 'Ludwig van Beethoven', 70, [0xFF7C5CFF, 0xFFE5245E],
             [melody(PIANO, "#{first_end} #{middle} #{second_end}"), melody(PIANO, left)])
  end

  def self.minuet_in_g
    opening = 'D5:4 G4:2 A4 B4 C5 D5:4 G4 G4 E5:4 C5:2 D5 E5 F#5 G5:4 G4 G4 C5:4 D5:2 C5 B4 A4 B4:4 C5:2 B4 A4 G4'
    melody = "#{opening} F#4:4 G4:2 A4 B4 G4 A4:12 #{opening} A4:4 B4:2 A4 G4 F#4 G4:12"
    roots = 'G2 G2 C3 G2 C3 G2 D3 D3 G2 G2 C3 G2 C3 G2 D3 G2'
    Song.new('Minuet in G', 'Christian Petzold', 110, [0xFFFFC145, 0xFFFF5E3A],
             [melody(ORGAN, melody), bass(roots, 3)])
  end

  def self.twinkle
    start = 'C5:4 C5 G5 G5 A5 A5 G5:8 F5:4 F5 E5 E5 D5 D5 C5:8'
    middle = 'G5:4 G5 F5 F5 E5 E5 D5:8'
    melody = "#{start} #{middle} #{middle} #{start}"
    roots = 'C3 C3 F2 C3 F2 C3 G2 C3 C3 F2 C3 G2 C3 F2 C3 G2 C3 C3 F2 C3 F2 C3 G2 C3'
    Song.new('Twinkle, Twinkle', 'Traditional', 110, [0xFF4C9AFF, 0xFF8B5CF6],
             [melody(FLUTE, melody), bass(roots, 2)])
  end

  # Three voices over the ground bass; the second violin plays what the
  # first played two bars before: a canon.
  def self.canon_in_d
    ground = 'D3:8 A2 B2 F#2 G2 D2 G2 A2'
    first = 'F#5:8 E5 D5 C#5 B4 A4 B4 C#5'
    second = 'D5:8 C#5 B4 A4 G4 F#4 G4 E4'
    third = 'D5:2 F#5 A5 G5 F#5 D5 F#5 E5 D5 B4 D5 A5 G5 B5 A5 G5 ' \
            'F#5 D5 E5 C#6 D6 F#6 A6 A5 B5 G5 A5 F#5 D5 D6 D6:3 C#6:1'
    Song.new('Canon in D', 'Johann Pachelbel', 60, [0xFFF6C177, 0xFF9C4A1A],
             [melody(STRINGS, "#{first} #{second} #{third} #{first} D5:16"),
              melody(STRINGS, "R:64 #{first} #{second} #{third} A4:16"),
              melody(BASS, "#{ground} #{ground} #{ground} #{ground} D3:16")])
  end

  # The opening: the left hand's bass note and chord in each bar, and the
  # melody that enters in the fifth.
  def self.gymnopedie
    phrase = 'R:4 F#5:4 A5:4 G5:4 F#5:4 C#5:4 B4:4 C#5:4 D5:4 A4:12 F#4:36'
    bars = 9 # pairs of bars after which the last pair ends the piece
    Song.new('Gymnopédie No. 1', 'Erik Satie', 72, [0xFF5EEAD4, 0xFF1E3A8A],
             [melody(SOFT_PIANO, "R:48 #{phrase} #{phrase} R:12 F#4:12"),
              melody(BASS, "#{'G2:12 D2:12 ' * bars}G2:12 D2:12"),
              melody(SOFT_PIANO, "#{'R:4 B3:8 R:4 A3:8 ' * bars}R:4 B3:8 A3:12"),
              melody(SOFT_PIANO, "#{'R:4 D4:8 R:4 C#4:8 ' * bars}R:4 D4:8 F#4:12")])
  end

  def self.mountain_king
    theme = 'B3:2 C#4 D4 E4 F#4 D4 F#4:4 F4:2 C#4 F4:4 E4:2 C4 E4:4 ' \
            'B3:2 C#4 D4 E4 F#4 D4 F#4 B4 A4 F#4 D4 F#4 A4:8'
    answer = 'F#4:2 G#4 A#4 B4 C#5 A#4 C#5:4 D5:2 A#4 D5:4 C#5:2 A#4 C#5:4 ' \
             'F#4:2 G#4 A#4 B4 C#5 A#4 C#5:4 D5:2 A#4 D5:4 C#5:8'
    steps = 'B2:2 R F#2 R B2 R F#2 R ' * 4
    answer_steps = 'F#2:2 R C#3 R F#2 R C#3 R ' * 4
    Song.new('In the Hall of the Mountain King', 'Edvard Grieg', 132, [0xFF4B5563, 0xFFB91C1C],
             [melody(PLUCK, "#{theme} #{answer} #{theme} #{answer} #{theme} B3:8"),
              melody(BASS, "#{steps}#{answer_steps}#{steps}#{answer_steps}#{steps}B2:8")])
  end
end
