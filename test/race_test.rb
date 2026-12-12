# Tests of the Race scenes on the host's Ruby:
#   ruby test/race_test.rb
# The scenes are plain Ruby, so CRuby can check what both engines must
# produce, and that the text the kernel carries is the text of the files.
require 'minitest/autorun'
require_relative '../apps/race/mandelbrot'
require_relative '../apps/race/plasma'
require_relative '../apps/race/queens'
require_relative '../apps/race/sources'

class RaceTest < Minitest::Test
  WIDTH = 48
  HEIGHT = 30

  def test_the_kernel_carries_the_text_of_the_scene_files
    { 'mandelbrot' => RaceSources::MANDELBROT, 'plasma' => RaceSources::PLASMA,
      'queens' => RaceSources::QUEENS }.each do |name, text|
      file = File.read(File.expand_path("../apps/race/#{name}.rb", __dir__))
      assert_equal file, text, "run ruby tools/race_sources.rb: #{name}.rb changed"
    end
  end

  def test_the_text_runs_in_a_module_of_its_own
    namespace = Module.new
    namespace.module_eval(RaceSources::QUEENS)
    queens = namespace.const_get(:RaceQueens).new(WIDTH, HEIGHT)
    queens.advance(queens.units)
    assert_equal 352, queens.solutions
    refute_same RaceQueens, namespace.const_get(:RaceQueens)
  end

  def test_queens_counts_the_same_in_slices
    queens = RaceQueens.new(WIDTH, HEIGHT)
    assert_equal 4, queens.advance(4)
    assert_equal 9, queens.advance(100)
    assert_equal 352, queens.solutions
    queens.start(1)
    assert_equal 0, queens.solutions
  end

  def test_pictures_are_filled_row_by_row
    [RaceMandelbrot, RacePlasma].each do |scene_class|
      scene = scene_class.new(WIDTH, HEIGHT)
      scene.start(3)
      assert_equal 10, scene.advance(10)
      assert(scene.pixels[0, 10 * WIDTH].all? { |pixel| pixel >> 24 == 0xFF })
      assert(scene.pixels[10 * WIDTH, WIDTH].all?(&:zero?))
      assert_equal HEIGHT, scene.advance(HEIGHT)
      assert(scene.pixels.all? { |pixel| pixel >> 24 == 0xFF })
    end
  end

  def test_a_round_gives_the_same_picture_again
    scene = RacePlasma.new(WIDTH, HEIGHT)
    scene.start(7)
    scene.advance(HEIGHT)
    first = scene.pixels.dup
    scene.start(8)
    scene.advance(HEIGHT)
    refute_equal first, scene.pixels
    scene.start(7)
    scene.advance(HEIGHT)
    assert_equal first, scene.pixels
  end
end
