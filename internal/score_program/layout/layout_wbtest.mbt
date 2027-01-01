///|
test "each operation is looked up by its number" {
  let image = ScoreImage(FixedArray::makei(operations.length(), i => i))
  for i, operation in operations {
    assert_eq(operation.code(), i)
    assert_eq(Node(i).operation(image), operation)
  }
}

///|
fn header(kind : ScoreKind) -> HeaderRecord {
  {
    milli_bpm: 96000,
    settings: [0.5, 1.0, 0.25, 0.75, 0.125, 2.0],
    kind,
    source_epoch: -3L,
  }
}

///|
test "a header has its tempo, its settings and its text" {
  for kind in [ScoreKind::Pattern, Song, RepeatingSong] {
    let image = ScoreImage(FixedArray::from_array(header(kind).to_words()))
    assert_eq(image.milli_bpm(), 96000)
    assert_eq(Array::makei(6, i => image.written_setting(i)), [
      0.5, 1.0, 0.25, 0.75, 0.125, 2.0,
    ])
    assert_eq(image.kind().code(), kind.code())
    assert_eq(image.source_epoch(), -3L)
  }
}

///|
test "a pattern has its members, their order and its route" {
  let test_image = TestImage()
  test_image.words.clear()
  ignore(test_image.append(header(Pattern).to_words()))
  let root = test_image.node(Silence)
  let table = PatternTable(
    test_image.append(pattern_words(root, members=2, is_song=false)),
  )
  let rows = Array::makei(2, i => {
    MemberRow(
      test_image.append(
        member_words(period=(3L, 2L), number=i, layers=[4 + i, 6]),
      ),
    )
  })
  let address = Address(test_image.append(address_words([7, 8, 9])))
  let image = test_image.image()
  let words = image.0
  words[BODY_SLOT] = table.0
  for i, row in rows {
    words[table.member_slot(i)] = row.0
    words[table.order_slot(2) + i] = 1 - i
    words[row.key().0] = address.0
    words[row.group_slot()] = 20 + i
  }
  let step = RouteStep(1)
  words[table.route_slot(2, is_song=false)] = Route::chain(step).0
  // Nothing is written over anything else.
  assert_true(table.root(image) == root)
  assert_eq(image.body(), table.0)
  assert_eq(table.member_count(image), 2)
  assert_true(table.route(image).innermost() == step)
  for i, row in rows {
    assert_eq(table.member_row(image, i).0, row.0)
    assert_eq(table.member_by_key(image, i), 1 - i)
    assert_eq((row.period_num(image), row.period_den(image)), (3L, 2L))
    assert_eq(row.key().address(image).0, address.0)
    assert_eq(row.key().number(image), i)
    assert_eq(row.rank_row(image), 20 + i)
    let layers = row.layers(image)
    assert_eq((layers.layer(image), layers.below().layer(image)), (4 + i, 6))
  }
  assert_eq(address.size(image), 4)
}

///|
test "a song has its parts in two orders, and what each plays" {
  let test_image = TestImage()
  test_image.words.clear()
  ignore(test_image.append(header(Song).to_words()))
  let root = test_image.node(Silence)
  let pattern = PatternTable(
    test_image.append(pattern_words(root, members=1, is_song=true)),
  )
  let layers = test_image.append([5])
  let section = SectionRow(
    test_image.append(section_words(pattern, rate=(2L, 3L))),
  )
  let names = ["verse", "end"].map(name => test_image.append(name_words(name)))
  let song : SongRecord = {
    length: (7L, 2L),
    parts: [
      { name: names[0], section, start: (0L, 1L), end: (3L, 2L), },
      { name: names[1], section, start: (3L, 2L), end: (7L, 2L), },
    ],
    by_name: [1, 0],
  }
  let body = test_image.append(song.to_words())
  let image = test_image.image()
  image.0[BODY_SLOT] = body
  image.0[pattern.member_slot(0)] = layers
  image.0[pattern.route_slot(1, is_song=true)] = no_route.0
  assert_eq((image.song_length_num(), image.song_length_den()), (7L, 2L))
  assert_eq(image.part_count(), 2)
  assert_eq(image.part_by_name(0).0, image.part(1).0)
  let part = image.part(1)
  assert_eq(part.name(image), names[1])
  assert_eq((part.start_num(image), part.start_den(image)), (3L, 2L))
  assert_eq((part.end_num(image), part.end_den(image)), (7L, 2L))
  let played = part.section(image)
  assert_eq((played.rate_num(image), played.rate_den(image)), (2L, 3L))
  assert_true(played.pattern(image).root(image) == root)
  assert_eq(
    played.pattern(image).member_row(image, 0).layers(image).layer(image),
    5,
  )
  assert_false(played.pattern(image).route(image).innermost().exists())
  assert_eq(image.name_size(names[0]), 3)
  assert_eq(image.name_size(names[1]), 2)
  assert_eq(names.map(name => image.name_text(name)), ["verse", "end"])
}

///|
test "a route goes outward through controls, effects and their clocks" {
  let test_image = TestImage()
  let node = test_image.node(Silence)
  let outer = ClockStep(
    test_image.append(clock_words(PlainBranch(node), outward=no_clock)),
  )
  let clock = ClockStep(
    test_image.append(clock_words(Operation(node), outward=outer)),
  )
  let effect = RouteStep(
    test_image.append(
      { outward: no_step, stands: Effect(0), clock: no_clock, }.to_words(),
    ),
  )
  let control = RouteStep(
    test_image.append(
      { outward: effect, stands: Control(node), clock, }.to_words(),
    ),
  )
  let table = test_image.append([
    Route::chain(effect).0,
    Route::chain(control).0,
  ])
  let image = test_image.image()
  let route = Route::table(table)
  assert_true(route.branch(image, 0).innermost() == effect)
  let step = route.branch(image, 1).innermost()
  assert_true(step == control)
  assert_true(step.effect(image) is None)
  assert_true(step.control(image) == node)
  assert_true(step.clock(image) == clock)
  assert_true(clock.node(image) == node && !clock.is_plain_branch(image))
  assert_true(clock.outward(image) == outer)
  assert_true(outer.node(image) == node && outer.is_plain_branch(image))
  assert_false(outer.outward(image).exists())
  assert_true(step.outward(image) == effect)
  assert_eq(effect.effect(image), Some(0))
  assert_false(effect.outward(image).exists())
}

///|
test "what a score needs is read back as it was measured" {
  let measured : MeasuredRecord = {
    ticks: 1L << 40,
    node_visits: 1,
    note_visits: 2,
    notes_made: 3,
    notes: 4,
    onset_reads: 5,
    depth: 6,
    highest_milli_bpm: 10,
    follower_reads: [8, 9],
  }
  let test_image = TestImage()
  let row = MeasuredRow(test_image.append(measured.to_words()))
  let image = test_image.image()
  assert_eq(row.ticks(image), 1L << 40)
  assert_eq(row.highest_milli_bpm(image), 10)
  assert_eq(
    [
      row.node_visits(image),
      row.note_visits(image),
      row.notes_made(image),
      row.notes(image),
      row.onset_reads(image),
      row.depth(image),
    ],
    [1, 2, 3, 4, 5, 6],
  )
  assert_eq([0, 1].map(pool => row.follower_reads(image, pool)), [8, 9])
}

///|
test "a rank row has its key and its children, and a stack its list" {
  let test_image = TestImage()
  let list = LayerList(test_image.append(layer_list_words([Row(3), Row(4)])))
  let fast : RankRecord = {
    height: 2,
    operation: Fast,
    values: [5, 6],
    arity: 1,
    children: [Row(7)],
  }
  let stack : RankRecord = {
    height: 3,
    operation: Stack,
    values: [],
    arity: 2,
    children: [List(list)],
  }
  let rows = [fast, stack].map(record => {
    RankRow(test_image.append(record.to_words()))
  })
  let table = RankTable(test_image.append(rank_table_words(2)))
  ignore(test_image.append([table.0]))
  let playable = test_image.words.length()
  let image = test_image.image()
  for i, row in rows {
    image.0[table.row_slot(i)] = row.0
  }
  let read = image.rank_table(playable)
  assert_eq(read.row_count(image), 2)
  assert_eq(Array::makei(2, i => read.row(image, i).0), rows.map(row => row.0))
  for i, record in [fast, stack] {
    let row = rows[i]
    let start = row.key_start()
    assert_eq(
      Array::makei(row.key_end(image) - start, k => image[start + k]),
      record.key(),
    )
    assert_eq(row.arity(image), record.arity)
  }
  assert_false(rows[0].is_stack(image))
  assert_true(rows[1].is_stack(image))
  assert_eq(rows[0].child(image, 0), 7)
  assert_true(LayerList::of_code(7) is None)
  let layers = LayerList::of_code(rows[1].child(image, 0)).unwrap()
  assert_eq(layers.length(image), 2)
  assert_eq([0, 1].map(i => layers.layer(image, i)), [3, 4])
}
