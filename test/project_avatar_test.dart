import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_builder/domain/models.dart';
import 'package:open_builder/features/projects/emoji_icons.dart';
import 'package:open_builder/ui/widgets.dart';

Widget _host(ProjectIcon? icon) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: ProjectAvatar(name: '发布管理平台', icon: icon),
        ),
      ),
    );

void main() {
  testWidgets('no icon falls back to monogram tile', (tester) async {
    await tester.pumpWidget(_host(null));
    expect(find.text('发'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(SvgPicture), findsNothing);
  });

  testWidgets('png data url renders bitmap image', (tester) async {
    final png = await emojiAssetToDataUrl(kEmojiIconAssets.first);
    await tester.pumpWidget(_host(ProjectIcon(override: png)));
    final img = tester.widget<Image>(find.byType(Image));
    expect(img.image, isA<MemoryImage>());
    expect(find.text('发'), findsNothing);
  });

  testWidgets('svg base64 data url routes to SvgPicture', (tester) async {
    final svg = base64Encode(utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">'
      '<circle cx="24" cy="24" r="20" fill="#3D7DDA"/></svg>',
    ));
    await tester.pumpWidget(
      _host(ProjectIcon(url: 'data:image/svg+xml;base64,$svg')),
    );
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('svg utf8 data url (non-base64) routes to SvgPicture',
      (tester) async {
    const payload =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">'
        '<circle cx="24" cy="24" r="20" fill="#3D7DDA"/></svg>';
    await tester.pumpWidget(
      _host(const ProjectIcon(url: 'data:image/svg+xml;utf8,$payload')),
    );
    expect(find.byType(SvgPicture), findsOneWidget);
  });

  testWidgets('invalid base64 data url falls back to monogram',
      (tester) async {
    await tester.pumpWidget(
      _host(const ProjectIcon(override: 'data:image/png;base64,@@not64@@')),
    );
    expect(find.text('发'), findsOneWidget);
  });

  testWidgets('corrupt image bytes fall back to monogram via errorBuilder',
      (tester) async {
    final garbage = base64Encode(List<int>.filled(64, 0x00));
    await tester.pumpWidget(
      _host(ProjectIcon(override: 'data:image/png;base64,$garbage')),
    );
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (DateTime.now().isBefore(deadline) &&
          find.text('发').evaluate().isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(find.text('发'), findsOneWidget);
  });

  testWidgets(
      'utf8 svg payload containing base64, literal still routes to SvgPicture',
      (tester) async {
    const payload = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">'
        '<image href="data:image/png;base64,AAAA"/>'
        '<circle cx="24" cy="24" r="20" fill="#3D7DDA"/></svg>';
    await tester.pumpWidget(
      _host(const ProjectIcon(url: 'data:image/svg+xml;utf8,$payload')),
    );
    expect(find.byType(SvgPicture), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('http url uses Image.network', (tester) async {
    await tester.pumpWidget(
      _host(const ProjectIcon(url: 'https://example.com/icon.png')),
    );
    final img = tester.widget<Image>(find.byType(Image));
    expect(img.image, isA<NetworkImage>());
  });
}
