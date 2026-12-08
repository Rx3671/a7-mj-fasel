import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/utils/html_parser.dart';

void main() {
  test('parses person filmography cards whose root is the movie anchor', () {
    final document = parser.parse('''
      <div class="category-items">
        <div class="category-item">
          <a class="Card-item movie-poster" href="/title/294707">
            <div class="image-background"
                 style="background-image: url('https://images.example.test/poster.jpg')"></div>
            <div class="title">Filmography title</div>
          </a>
        </div>
      </div>
    ''');

    final works = HtmlParser.parseMovies(document);

    expect(works, hasLength(1));
    expect(works.single.contentUrl, '/title/294707');
    expect(works.single.title, 'Filmography title');
    expect(works.single.imageUrl, 'https://images.example.test/poster.jpg');
  });

  test('keeps the nested anchor URL on person movie-poster cards', () {
    final document = parser.parse('''
      <div class="category-items">
        <div class="category-item">
          <div class="Card-item movie-poster">
            <a href="/title/294707?episode_id=episode-7">
              <div class="image-background"
                   style="background-image: url(https://images.example.test/poster.jpg)"></div>
              <div class="post-title">Filmography title</div>
            </a>
          </div>
        </div>
      </div>
    ''');

    final works = HtmlParser.parseMovies(document);

    expect(works, hasLength(1));
    expect(works.single.contentUrl, '/title/294707?episode_id=episode-7');
    expect(works.single.dataType, 'series');
  });
}
