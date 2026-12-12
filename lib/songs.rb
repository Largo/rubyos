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

  NOTE_STEPS = { 'C' => 0, 'D' => 2, 'E' => 4, 'F' => 5, 'G' => 7, 'A' => 9, 'B' => 11 }.freeze

  def self.all
    @all ||= [ode_to_joy, greensleeves, fur_elise, minuet_in_g, twinkle]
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
end
