# The text of the Code editor: its lines, the cursor, the selection and an
# undo history. Positions are a line index and a column (characters).
# It knows nothing about drawing; apps/code.rb draws it.

# One step of the undo history, as a difference: added lines from line
# first_line on took the place of the lines in removed. The cursor is where it
# was before the step.
class TextChange
  attr_reader :first_line, :removed, :added, :cursor_line, :cursor_column

  def initialize(first_line, removed, added, cursor_line, cursor_column)
    @first_line = first_line
    @removed = removed
    @added = added
    @cursor_line = cursor_line
    @cursor_column = cursor_column
  end
end

class TextBuffer
  UNDO_LIMIT = 200
  OPENING_BRACKETS = '([{'.freeze
  CLOSING_BRACKETS = ')]}'.freeze
  QUOTES = "\"'`".freeze
  BRACKET_SEARCH_LINES = 400 # how far a matching bracket is looked for
  INDENT = '  '.freeze
  # a line that starts with one of these opens a block: Enter indents after it
  OPENERS = %w[def class module if unless while until case begin for else elsif when rescue ensure].freeze
  # a line that is only one of these closes a block: it moves back one level
  CLOSERS = %w[end else elsif when rescue ensure }].freeze
  # def name(args) = body: a whole method on one line
  ENDLESS_DEF = /\A\s*def\s+[\w.]+[?!]?(\([^)]*\))?\s+=\s/

  attr_reader :lines, :cursor_line, :cursor_column, :anchor_line, :anchor_column, :version

  def initialize(text)
    @undo = []
    @redo = []
    @step_lines = [] # the lines as they were when the current undo step began
    @step_open = false
    @step_cursor_line = 0
    @step_cursor_column = 0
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

  # Ctrl+Left and Ctrl+Right: to the start of the word before, or the end
  # of the word after; at the edge of a line, to the next line
  def move_word(direction, selecting: false)
    text = current_line
    column = @cursor_column
    if direction < 0
      return move_left(selecting: selecting) if column == 0

      column -= 1 while column > 0 && !word_char?(text[column - 1])
      column -= 1 while column > 0 && word_char?(text[column - 1])
    else
      return move_right(selecting: selecting) if column == text.length

      column += 1 while column < text.length && !word_char?(text[column])
      column += 1 while column < text.length && word_char?(text[column])
    end
    move_to(@cursor_line, column, selecting: selecting)
  end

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

  def select(first_line, first_column, last_line, last_column)
    @anchor_line = first_line
    @anchor_column = first_column
    @cursor_line = last_line.clamp(0, @lines.size - 1)
    @cursor_column = last_column.clamp(0, current_line.length)
    @goal_column = @cursor_column
    @last_edit = ''
  end

  # the lines a selection touches (the cursor's line without one); a
  # selection that ends at the start of a line does not touch that line
  def selected_lines
    return [@cursor_line, @cursor_line] unless selection?

    first_line, _first_column, last_line, last_column = selection_range
    last_line -= 1 if last_column == 0 && last_line > first_line
    [first_line, last_line]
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

  # Tab: spaces up to the next indentation level; with a selection, its
  # lines move one level to the right
  def tab
    return shift_lines(1) if selection?

    insert(' ' * (INDENT.length - (@cursor_column % INDENT.length)))
  end

  # Shift+Tab: the cursor line, or the selected lines, one level to the left
  def outdent = shift_lines(-1)

  # Ctrl+/: the lines get a "# " in front, or lose it when all have one
  def toggle_comment
    first, last = selected_lines
    remember('comment')
    commented = all_commented?(first, last)
    (first..last).each do |index|
      text = @lines[index]
      next if text.strip.empty?

      indent = indentation(text)
      body = from(text, indent)
      @lines[index] = text[0, indent] + (commented ? body.sub(/\A# ?/, '') : "# #{body}")
    end
    clamp_selection
    changed
  end

  # true when every line from first to last that is not blank is a comment
  def all_commented?(first, last)
    (first..last).each do |index|
      text = @lines[index].lstrip
      return false unless text.empty? || text.start_with?('#')
    end
    true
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
      after = empty_pair? ? @cursor_column + 1 : @cursor_column # "(|)" goes as a whole
      @lines[@cursor_line] = current_line[0, @cursor_column - count] + from(current_line, after)
      @cursor_column -= count
    end
    @goal_column = @cursor_column
    changed
  end

  # ---- searching ----

  # Where query is found next, walking from (line_index, column) in
  # direction 1 or -1 and around the ends of the text: [line, column], or
  # []. A query without capitals also finds capitals.
  def find(query, line_index, column, direction)
    return [] if query.empty?

    fold = query == query.downcase
    (@lines.size + 1).times do
      text = fold ? @lines[line_index].downcase : @lines[line_index]
      found = find_in_line(text, query, column, direction)
      return [line_index, found] if found >= 0

      line_index = (line_index + direction) % @lines.size
      column = direction > 0 ? 0 : @lines[line_index].length
    end
    []
  end

  def find_in_line(text, query, column, direction)
    return -1 if column < 0

    found = direction > 0 ? text.index(query, column) : text.rindex(query, column)
    found || -1
  end

  def count_matches(query)
    return 0 if query.empty?

    fold = query == query.downcase
    total = 0
    @lines.each { |line| total += (fold ? line.downcase : line).scan(query).size }
    total
  end

  # ---- brackets and quotes ----

  # Types one character as an editor does: an opening bracket or quote
  # brings its closing one, and a closing one typed in front of itself
  # only steps over it. Selected text is wrapped instead of replaced.
  def type(char)
    return wrap_selection(char) if selection? && !closer_for(char).empty?
    return move_right if char == char_after_cursor && (CLOSING_BRACKETS.include?(char) || QUOTES.include?(char))

    closer = closer_for(char)
    insert(char)
    return if closer.empty? || !pairs_here?(char)

    @lines[@cursor_line] = current_line[0, @cursor_column] + closer + from(current_line, @cursor_column)
    changed
  end

  # what closes the bracket or quote char, or '' for any other character
  def closer_for(char)
    case char
    when '(' then ')'
    when '[' then ']'
    when '{' then '}'
    when '"', "'", '`' then char
    else ''
    end
  end

  # [line, column, line, column] of the bracket beside the cursor and its
  # partner, or [] when there is none. Strings and comments are not told apart.
  def matching_brackets
    column = bracket_column
    return [] if column < 0

    char = current_line[column]
    opening = OPENING_BRACKETS.index(char)
    partner = opening ? CLOSING_BRACKETS[opening] : OPENING_BRACKETS[CLOSING_BRACKETS.index(char)]
    found = find_partner(char, partner, column, opening ? 1 : -1)
    found.empty? ? [] : [@cursor_line, column, found[0], found[1]]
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

  # ---- undo and redo: each run of edits is kept as the lines it changed ----

  def can_undo? = @step_open || !@undo.empty?
  def can_redo? = !@redo.empty?

  def undo
    close_step
    return if @undo.empty?

    @redo << swap(@undo.pop)
  end

  def redo
    return if @redo.empty?

    close_step
    @undo << swap(@redo.pop)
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

  # One undo step for a run of the same edit (typing a word is one step).
  # While a step is open, @step_lines is the list of lines from before it:
  # the lines themselves are shared with the text, since an edit puts a new
  # String in place of a line and never changes one.
  def remember(kind)
    return if @step_open && kind == @last_edit && kind != 'cut' && !selection?

    close_step
    @last_edit = kind
    @step_lines = @lines.dup
    @step_cursor_line = @cursor_line
    @step_cursor_column = @cursor_column
    @step_open = true
    @redo.clear
  end

  # the open step becomes a TextChange: what differs between the lines
  # before it and now, found from both ends
  def close_step
    return unless @step_open

    @step_open = false
    before = @step_lines
    @step_lines = []
    same_start = 0
    limit = [before.size, @lines.size].min
    same_start += 1 while same_start < limit && before[same_start] == @lines[same_start]
    same_end = 0
    same_end += 1 while same_end < limit - same_start && before[-1 - same_end] == @lines[-1 - same_end]
    return if same_start == before.size && before.size == @lines.size # nothing changed

    removed = before[same_start, before.size - same_start - same_end]
    @undo << TextChange.new(same_start, removed, @lines.size - same_start - same_end,
                            @step_cursor_line, @step_cursor_column)
    @undo.shift if @undo.size > UNDO_LIMIT
  end

  # undoes a change; answers the change that does it again
  def swap(change)
    replaced = @lines[change.first_line, change.added]
    inverse = TextChange.new(change.first_line, replaced, change.removed.size, @cursor_line, @cursor_column)
    change.added.times { @lines.delete_at(change.first_line) }
    change.removed.each_with_index { |line, offset| @lines.insert(change.first_line + offset, line) }
    @lines << +'' if @lines.empty?
    @cursor_line = change.cursor_line.clamp(0, @lines.size - 1)
    @cursor_column = change.cursor_column.clamp(0, current_line.length)
    @goal_column = @cursor_column
    @last_edit = ''
    deselect
    changed
    inverse
  end

  # the selected lines (or the cursor's) one level in (1) or out (-1)
  def shift_lines(direction)
    first, last = selected_lines
    remember(direction > 0 ? 'indent' : 'outdent')
    (first..last).each do |index|
      text = @lines[index]
      moved = direction > 0 ? INDENT.length : -[indentation(text), INDENT.length].min
      next if moved == 0 || text.empty?

      @lines[index] = moved > 0 ? INDENT + text : from(text, -moved)
      shift_columns(index, moved)
    end
    @goal_column = @cursor_column
    changed
  end

  # the cursor and the anchor move with the text of their line
  def shift_columns(index, moved)
    @cursor_column = [@cursor_column + moved, 0].max if index == @cursor_line
    @anchor_column = [@anchor_column + moved, 0].max if index == @anchor_line
  end

  def clamp_selection
    @cursor_column = @cursor_column.clamp(0, current_line.length)
    @anchor_column = @anchor_column.clamp(0, @lines[@anchor_line].length) if @anchor_line >= 0
    @goal_column = @cursor_column
  end

  def char_after_cursor = @cursor_column < current_line.length ? current_line[@cursor_column] : ''

  # the cursor sits between a bracket or quote and its closing one
  def empty_pair?
    return false if @cursor_column == 0

    closer = closer_for(current_line[@cursor_column - 1])
    !closer.empty? && closer == char_after_cursor
  end

  # A closing bracket or quote is added only where it helps: before the
  # end of the line, a space or another closing bracket; and a quote not
  # right after a word (the apostrophe of don't).
  def pairs_here?(char)
    following = char_after_cursor
    return false unless following.empty? || following == ' ' || CLOSING_BRACKETS.include?(following)
    return true unless QUOTES.include?(char)

    before = @cursor_column >= 2 ? current_line[@cursor_column - 2] : ' '
    !word_char?(before) && before != char
  end

  def wrap_selection(char)
    selected = selected_text
    first_line, first_column, = selection_range
    insert(char + selected + closer_for(char))
    last_line = @cursor_line
    last_column = @cursor_column - 1
    select(first_line, first_column + 1, last_line, last_column)
  end

  # the column of the bracket after the cursor, else of the one before it, else -1
  def bracket_column
    text = current_line
    brackets = OPENING_BRACKETS + CLOSING_BRACKETS
    return @cursor_column if @cursor_column < text.length && brackets.include?(text[@cursor_column])
    return @cursor_column - 1 if @cursor_column > 0 && brackets.include?(text[@cursor_column - 1])

    -1
  end

  # walks from the bracket char at column of the cursor line to its partner,
  # counting the brackets of the same kind in between; [line, column] or []
  def find_partner(char, partner, column, direction)
    depth = 0
    line_index = @cursor_line
    BRACKET_SEARCH_LINES.times do
      text = @lines[line_index]
      while column >= 0 && column < text.length
        depth += 1 if text[column] == char
        depth -= 1 if text[column] == partner
        return [line_index, column] if depth == 0

        column += direction
      end
      line_index += direction
      return [] if line_index < 0 || line_index >= @lines.size

      column = direction > 0 ? 0 : @lines[line_index].length - 1
    end
    []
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
