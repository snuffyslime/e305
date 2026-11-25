import 'dart:collection';

import 'package:e305/data/posts/post_summary.dart';
import 'package:e305/ui/search/justified_post_grid.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

PlacedJustifiedTile _tile(int index, double start, double height) {
  return PlacedJustifiedTile(
    post: PostSummary.fromJson({'id': index + 1}),
    rowIndex: index,
    geometry: SliverGridGeometry(
      scrollOffset: start,
      crossAxisOffset: 0,
      mainAxisExtent: height,
      crossAxisExtent: 100,
    ),
  );
}

class _MeasuredTiles extends ListBase<PlacedJustifiedTile> {
  _MeasuredTiles(this._items);

  final List<PlacedJustifiedTile> _items;
  var reads = 0;

  @override
  int get length => _items.length;

  @override
  set length(int value) => throw UnsupportedError('Fixed list');

  @override
  PlacedJustifiedTile operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, PlacedJustifiedTile value) =>
      throw UnsupportedError('Fixed list');
}

void main() {
  test('viewport intersection handles foldable overlaps and exact edges', () {
    final layout = JustifiedGridLayout(
      items: [_tile(0, 0, 100), _tile(1, 10, 20), _tile(2, 60, 40)],
      crossAxisCount: 2,
      mainAxisSpacing: 4,
      maxScrollOffset: 100,
    );

    expect(layout.visibleTileIndices(30, 60), [0]);
    expect(layout.visibleTileIndices(59, 61), [0, 2]);
    expect(layout.visibleTileIndices(99, 100), [0, 2]);
    expect(layout.visibleTileIndices(100, 110), isEmpty);
    expect(layout.visibleTileIndices(61, 61), isEmpty);
  });

  test('deep viewport lookup reads only geometry near the viewport', () {
    final items = _MeasuredTiles([
      for (var index = 0; index < 20000; index++)
        _tile(index, index * 104.0, 100),
    ]);
    final layout = JustifiedGridLayout(
      items: items,
      crossAxisCount: 1,
      mainAxisSpacing: 4,
      maxScrollOffset: 20000 * 104 - 4,
    );
    layout.visibleTileIndices(0, 100).toList();
    items.reads = 0;

    const start = 19800 * 104.0;
    const end = 19803 * 104.0;
    final linearMatches = <int>[];
    for (var index = 0; index < items.length; index++) {
      final geometry = items[index].geometry;
      if (geometry.trailingScrollOffset <= start) continue;
      if (geometry.scrollOffset >= end) break;
      linearMatches.add(index);
    }
    expect(items.reads, 19804);

    items.reads = 0;
    expect(layout.visibleTileIndices(start, end), linearMatches);
    expect(items.reads, 4);
  });
}
