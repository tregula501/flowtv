import 'package:flowtv/presentation/widgets/common/list_place.dart';
import 'package:flutter_test/flutter_test.dart';

/// Rows of 100 with gaps of 10, like cards.
ListSection _cards(
  String name,
  int count, {
  int first = 0,
  required int columns,
  double above = 0,
}) =>
    ListSection(
      name,
      [for (var i = 0; i < count; i++) first + i],
      above: above,
      columns: columns,
      columnWidth: 200,
      rowHeight: 100,
      gap: 10,
    );

void main() {
  const viewport = 500.0;

  ListLayout grid(int columns, {int count = 200}) =>
      ListLayout([_cards('a', count, columns: columns)]);

  /// How far below the top edge an item is.
  double heightOf(ListPlace place, ListLayout layout, ListItem item) =>
      layout.placeOf(item)!.top - place.offset;

  test('the height is that of all rows, headings and gaps', () {
    expect(grid(5, count: 0).height, 0);
    expect(grid(5, count: 1).height, 100);
    expect(grid(5, count: 6).height, 210);
    final page = ListLayout([
      _cards('a', 3, columns: 2, above: 40),
      _cards('b', 0, columns: 2, above: 20),
      _cards('c', 2, columns: 2, above: 30),
    ], below: 16);
    expect(page.height, 40 + 210 + 20 + 30 + 100 + 16);
    expect(page.placeOf(('c', 1)), (top: 300.0, height: 100.0));
    expect(page.placeOf(('b', 1)), isNull);
  });

  test('the pressed item stays where it is with more and fewer columns', () {
    // In the first row, somewhere, and in the last one.
    for (final (offset, y) in [(0.0, 50.0), (2200.0, 260.0), (3890.0, 450.0)]) {
      final place = ListPlace()
        ..follow(grid(5), viewport: viewport)
        ..scrollTo(offset)
        ..press(Offset(16 + 3 * 200 + 20, y));
      final item = ('a', (offset + y) ~/ 110 * 5 + 3);
      final before = heightOf(place, grid(5), item);
      for (final columns in [3, 2, 8, 1, 3]) {
        final layout = grid(columns);
        place.follow(layout, viewport: viewport);
        final end = layout.height - viewport;
        expect(place.offset, inInclusiveRange(0, end));
        if (place.offset > 0 && place.offset < end) {
          expect(heightOf(place, layout, item), moreOrLessEquals(before));
        }
      }
      // Also where there was no room for it on the way.
      place.follow(grid(5), viewport: viewport);
      expect(place.offset, moreOrLessEquals(offset));
    }
  });

  test('without a press it is what is playing, if that is in sight', () {
    ListPlace at(double offset) => ListPlace()
      ..follow(grid(5), viewport: viewport)
      ..play({('a', 57)})
      ..scrollTo(offset);

    var place = at(1000)..follow(grid(3), viewport: viewport);
    expect(heightOf(place, grid(3), ('a', 57)), 11 * 110 - 1000);

    // Otherwise the first one of which nothing is cut off.
    place = at(2250)..follow(grid(3), viewport: viewport);
    expect(heightOf(place, grid(3), ('a', 105)), 21 * 110 - 2250);

    // At the top, it is the top.
    place = ListPlace()
      ..follow(grid(5), viewport: viewport)
      ..follow(grid(3), viewport: viewport);
    expect(place.offset, 0);

    // One that was opened with the keyboard after all that.
    place = at(1000)
      ..follow(grid(3), viewport: viewport)
      ..play({('a', 53)});
    final before = heightOf(place, grid(3), ('a', 53));
    place.follow(grid(2), viewport: viewport);
    expect(heightOf(place, grid(2), ('a', 53)), before);
  });

  test('is still in sight when there is less height', () {
    final place = ListPlace()
      ..follow(grid(3), viewport: 1000)
      ..scrollTo(2000)
      ..press(const Offset(20, 900));
    place.follow(grid(5), viewport: viewport);
    expect(heightOf(place, grid(5), ('a', 78)), viewport - 100);
    place.follow(grid(3), viewport: 1000);
    expect(place.offset, 2000);
  });

  test('scrolling sets another one', () {
    final place = ListPlace()
      ..follow(grid(5), viewport: viewport)
      ..scrollTo(2200)
      ..press(const Offset(20, 50))
      ..follow(grid(3), viewport: viewport);
    place.scrollTo(place.offset + 1100);
    final before = place.offset;
    place
      ..follow(grid(5), viewport: viewport)
      ..follow(grid(3), viewport: viewport);
    expect(place.offset, moreOrLessEquals(before));
    place.follow(grid(5), viewport: viewport);
    expect(place.offset, isNot(moreOrLessEquals(2200)));
  });

  test('a short list has nowhere to go', () {
    final place = ListPlace()
      ..follow(grid(5, count: 12), viewport: viewport)
      ..press(const Offset(20, 120))
      ..follow(grid(4, count: 12), viewport: viewport);
    expect(place.offset, 0);
    // Now it does not fit any more.
    place.follow(grid(1, count: 12), viewport: viewport);
    expect(heightOf(place, grid(1, count: 12), ('a', 5)), 110);
  });

  test('new rows above change nothing below them', () {
    ListLayout page(int yours, int later, {String filter = ''}) => ListLayout([
          _cards('now$filter', 9, columns: 3, above: 60),
          if (yours > 0) _cards('yours', yours, columns: 3, above: 50),
          _cards('later$filter', later, first: 100, columns: 3, above: 50),
        ]);
    final place = ListPlace()
      ..follow(page(3, 60), viewport: viewport)
      ..scrollTo(1000);
    // The first row that is not cut.
    const item = ('later', 112);
    final before = heightOf(place, page(3, 60), item);
    place.follow(page(4, 60), viewport: viewport);
    expect(place.offset, 1110);
    expect(heightOf(place, page(4, 60), item), before);
    // Not even if the whole section comes and goes.
    place.follow(page(0, 60), viewport: viewport);
    expect(place.offset, 1000 - 150);

    // With another filter it is another list.
    place.follow(page(0, 90, filter: ' nba'), viewport: viewport);
    expect(place.offset, 1000 - 150);
  });

  test('does not follow an item that goes somewhere else', () {
    ListLayout order(List<int> ids) => ListLayout([
          ListSection('a', ids, rowHeight: 100),
        ]);
    final ids = [for (var i = 0; i < 50; i++) i];
    final place = ListPlace()
      ..follow(order(ids), viewport: viewport)
      ..scrollTo(1000);
    // The first one in sight is the last one now.
    place.follow(order([...ids]..remove(10)..add(10)), viewport: viewport);
    expect(place.offset, 1000);

    // Unless it was to stay already.
    place
      ..follow(ListLayout([ListSection('a', ids, rowHeight: 80)]),
          viewport: viewport)
      ..follow(order([...ids.reversed]), viewport: viewport);
    expect(heightOf(place, order([...ids.reversed]), ('a', 11)), 0);
  });

  test('a pressed item that was gone for a while is like any other', () {
    ListLayout page(List<int> ids, {required int columns}) => ListLayout([
          ListSection('a', ids,
              columns: columns, columnWidth: 200, rowHeight: 100),
        ]);
    final others = [for (var i = 1; i < 100; i++) i];
    final place = ListPlace()
      ..follow(page([0, ...others], columns: 5), viewport: viewport)
      ..press(const Offset(20, 50))
      ..follow(page(others, columns: 5), viewport: viewport)
      // It comes back at the end.
      ..follow(page([...others, 0], columns: 5), viewport: viewport)
      ..follow(page([...others, 0], columns: 3), viewport: viewport);
    expect(place.offset, 0);
  });
}
