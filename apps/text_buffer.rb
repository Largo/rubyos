# The text of the Code editor: its lines, the cursor, the selection and an
# undo history. Positions are a line index and a column (characters).
# It knows nothing about drawing; apps/code.rb draws it.
class TextBuffer
  UNDO_LIMIT = 100
  INDENT = '  '.freeze
  # a line that starts with one of these opens a block: Enter indents after it
  OPENERS = %w[def class module if unless while until case begin for else elsif when rescue ensure].freeze
  # a line that is only one of these closes a block: it moves back one level
  CLOSERS = %w[end else elsif when rescue ensure }].freeze
  # def name(args) = body: a whole method on one line
  ENDLESS_DEF = /\A\s*def\s+[\w.]+[?!]?(\([^)]*\))?\s+=\s/

  attr_reader :lines, :cursor_line, :cursor_column, :anchor_line, :anchor_column, :version

  def initialize(text)
    @undo_texts = []
    @undo_lines = []
    @undo_columns = []
    @last_edit = ''
    @version = 0
    replace(text)
  end

  # ---- the whole text ----

  def replace(text)
    @lines = text.split("\n", -1)
    @lines << +'' if @lines.empty?
    @cursor_line = 0
    @cursor_column = 0
    @goal_column = 0
    deselect
    changed
  end

  def text = @lines.join("\n")
  def line_count = @lines.size
  def line(index) = @lines[index]
  def current_line = @lines[@cursor_line]

  # ---- the cursor ----

  def move_to(line_index, column, selecting: false)
    start_selection if selecting
    deselect unless selecting
    @cursor_line = line_index.clamp(0, @lines.size - 1)
    @cursor_column = column.clamp(0, current_line.length)
    @goal_column = @cursor_column
    @last_edit = ''
  end

  def move_left(selecting: false)
    return collapse_selection(true) if selection? && !selecting

    if @cursor_column > 0
      move_to(@cursor_line, @cursor_column - 1, selecting: selecting)
    elsif @cursor_line > 0
      move_to(@cursor_line - 1, @lines[@cursor_line - 1].length, selecting: selecting)
    end
  end

  def move_right(selecting: false)
    return collapse_selection(false) if selection? && !selecting

    if @cursor_column < current_line.length
      move_to(@cursor_line, @cursor_column + 1, selecting: selecting)
    elsif @cursor_line < @lines.size - 1
      move_to(@cursor_line + 1, 0, selecting: selecting)
    end
  end

  # up and down keep the column the cursor had before (the goal column)
  def move_vertically(count, selecting: false)
    goal = @goal_column
    move_to(@cursor_line + count, goal, selecting: selecting)
    @goal_column = goal
  end

  # Home goes to the first non-blank character, then to column 0
  def move_home(selecting: false)
    indent = indentation(current_line)
    move_to(@cursor_line, @cursor_column == indent ? 0 : indent, selecting: selecting)
  end

  def move_end(selecting: false) = move_to(@cursor_line, current_line.length, selecting: selecting)

  # ---- the selection: from the anchor to the cursor ----

  def selection? = @anchor_line >= 0 && (@anchor_line != @cursor_line || @anchor_column != @cursor_column)

  def deselect
    @anchor_line = -1
    @anchor_column = -1
  end

  def start_selection
    return if @anchor_line >= 0

    @anchor_line = @cursor_line
    @anchor_column = @cursor_column
  end

  def select_all
    @anchor_line = 0
    @anchor_column = 0
    @cursor_line = @lines.size - 1
    @cursor_column = current_line.length
  end

  # the word around the cursor (a double click)
  def select_word
    text = current_line
    first = @cursor_column
    first -= 1 while first > 0 && word_char?(text[first - 1])
    last = @cursor_column
    last += 1 while last < text.length && word_char?(text[last])
    @anchor_line = @cursor_line
    @anchor_column = first
    @cursor_column = last
  end

  # [first line, first column, last line, last column], in text order
  def selection_range
    if @anchor_line < @cursor_line || (@anchor_line == @cursor_line && @anchor_column < @cursor_column)
      [@anchor_line, @anchor_column, @cursor_line, @cursor_column]
    else
      [@cursor_line, @cursor_column, @anchor_line, @anchor_column]
    end
  end

  def selected_text
    return '' unless selection?

    first_line, first_column, last_line, last_column = selection_range
    return @lines[first_line][first_column...last_column] if first_line == last_line

    parts = [from(@lines[first_line], first_column)]
    ((first_line + 1)...last_line).each { |index| parts << @lines[index] }
    parts << @lines[last_line][0, last_column]
    parts.join("\n")
  end

  # the columns of line index that are selected, as [first, last]; [0, 0] for none
  def selected_columns(index)
    return [0, 0] unless selection?

    first_line, first_column, last_line, last_column = selection_range
    return [0, 0] if index < first_line || index > last_line

    first = index == first_line ? first_column : 0
    last = index == last_line ? last_column : @lines[index].length + 1 # +1: the newline
    [first, last]
  end

  # ---- editing ----

  # types text (one character, or pasted text with newlines) at the cursor
  def insert(text)
    remember(text == ' ' || text.include?("\n") ? 'space' : 'type')
    delete_selection
    pieces = text.split("\n", -1)
    head = current_line[0, @cursor_column]
    tail = from(current_line, @cursor_column)
    if pieces.size == 1
      @lines[@cursor_line] = head + text + tail
      @cursor_column += text.length
    else
      @lines[@cursor_line] = head + pieces[0]
      index = 1
      while index < pieces.size - 1
        @lines.insert(@cursor_line + index, pieces[index])
        index += 1
      end
      @lines.insert(@cursor_line + index, pieces[-1] + tail)
      @cursor_line += pieces.size - 1
      @cursor_column = pieces[-1].length
    end
    @goal_column = @cursor_column
    changed
  end

  # Enter: a new line with the indentation of this one, one level more
  # after a line that opens a block
  def newline
    before = current_line[0, @cursor_column]
    indent = indentation(before)
    indent += INDENT.length if opens_block?(before)
    insert("\n#{' ' * indent}")
  end

  # after typing: a line that became `end` (or else, when...) moves back one level
  def dedent_closer
    text = current_line
    indent = indentation(text)
    return unless indent >= INDENT.length && @cursor_column == text.length && CLOSERS.include?(text.strip)

    above = previous_indentation
    return unless above.between?(indent - INDENT.length, indent)

    @lines[@cursor_line] = from(text, INDENT.length)
    @cursor_column -= INDENT.length
    @goal_column = @cursor_column
    changed
  end

  # Tab: spaces up to the next indentation level
  def tab
    insert(' ' * (INDENT.length - (@cursor_column % INDENT.length)))
  end

  # Shift+Tab: the cursor line one level to the left
  def outdent
    removed = [indentation(current_line), INDENT.length].min
    return if removed == 0

    remember('outdent')
    @lines[@cursor_line] = from(current_line, removed)
    @cursor_column = [@cursor_column - removed, 0].max
    @goal_column = @cursor_column
    changed
  end

  def backspace
    return erase_selection if selection?
    return if @cursor_line == 0 && @cursor_column == 0

    remember('erase')
    if @cursor_column == 0
      join_with_previous_line
    else
      # in the indentation, one level at a time
      count = 1
      count = INDENT.length if @cursor_column >= INDENT.length && current_line[0, @cursor_column].strip.empty?
      @lines[@cursor_line] = current_line[0, @cursor_column - count] + from(current_line, @cursor_column)
      @cursor_column -= count
    end
    @goal_column = @cursor_column
    changed
  end

  def delete_forward
    return erase_selection if selection?

    remember('delete')
    if @cursor_column < current_line.length
      @lines[@cursor_line] = current_line[0, @cursor_column] + from(current_line, @cursor_column + 1)
    elsif @cursor_line < @lines.size - 1
      @lines[@cursor_line] = current_line + @lines.delete_at(@cursor_line + 1)
    end
    changed
  end

  def erase_selection
    remember('cut')
    delete_selection
    changed
  end

  # ---- undo: a snapshot of the text before each run of edits ----

  def can_undo? = !@undo_texts.empty?

  def undo
    return unless can_undo?

    @lines = @undo_texts.pop.split("\n", -1)
    @lines << +'' if @lines.empty?
    @cursor_line = @undo_lines.pop.clamp(0, @lines.size - 1)
    @cursor_column = @undo_columns.pop.clamp(0, current_line.length)
    @goal_column = @cursor_column
    @last_edit = ''
    deselect
    changed
  end

  def indentation(text)
    count = 0
    count += 1 while count < text.length && text[count] == ' '
    count
  end

  private

  # the characters of text from column on
  def from(text, column) = text[column, text.length - column] || ''

  def changed
    @version += 1
  end

  # one snapshot for a run of the same edit (typing a word is one undo step)
  def remember(kind)
    return if kind == @last_edit && kind != 'cut' && !selection?

    @last_edit = kind
    @undo_texts << text
    @undo_lines << @cursor_line
    @undo_columns << @cursor_column
    return if @undo_texts.size <= UNDO_LIMIT

    @undo_texts.shift
    @undo_lines.shift
    @undo_columns.shift
  end

  def delete_selection
    return unless selection?

    first_line, first_column, last_line, last_column = selection_range
    @lines[first_line] = @lines[first_line][0, first_column] + from(@lines[last_line], last_column)
    (last_line - first_line).times { @lines.delete_at(first_line + 1) }
    @cursor_line = first_line
    @cursor_column = first_column
    @goal_column = first_column
    deselect
  end

  def collapse_selection(to_start)
    first_line, first_column, last_line, last_column = selection_range
    deselect
    to_start ? move_to(first_line, first_column) : move_to(last_line, last_column)
  end

  def join_with_previous_line
    above = @lines[@cursor_line - 1]
    @cursor_column = above.length
    @lines[@cursor_line - 1] = above + @lines.delete_at(@cursor_line)
    @cursor_line -= 1
  end

  def opens_block?(text)
    words = text.strip.split
    return false if words.empty? || words[-1] == 'end' || text.match?(ENDLESS_DEF)
    return true if OPENERS.include?(words[0])

    words[-1] == 'do' || words[-1] == '{' || text.match?(/\bdo\s*\|[^|]*\|\s*\z/) || text.match?(/\{\s*\|[^|]*\|\s*\z/)
  end

  # the indentation of the nearest line above the cursor that is not blank
  def previous_indentation
    index = @cursor_line - 1
    index -= 1 while index >= 0 && @lines[index].strip.empty?
    index >= 0 ? indentation(@lines[index]) : 0
  end

  def word_char?(char) = char.match?(/\w/)
end
