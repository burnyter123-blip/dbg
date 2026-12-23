import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/screen/pointer_sender.dart';
import 'package:rdbg_app/screen/remote_screen.dart';
import 'package:rdbg_app/screen/screen_view.dart';
import 'package:rdbg_app/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_backend.dart';

const _screen = ui.Size(1920, 1080);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('positions', () {
    test('of a screen between bars', () {
      final view = ScreenView(_screen, const ui.Size(960, 740));
      expect(view.scale, 0.5);
      expect(view.origin, const ui.Offset(0, 100));
      expect(view.toScreen(const ui.Offset(480, 370)), (960, 540));
      expect(view.contains(const ui.Offset(480, 99)), false);
      expect(view.contains(const ui.Offset(480, 100)), true);
      expect(view.toScreen(const ui.Offset(-5, 99)), (0, 0));
      expect(view.toScreen(const ui.Offset(960, 740)), (1919, 1079));
      expect(view.visibleArea, isNull);
    });

    test('of an enlarged part', () {
      final view = ScreenView(_screen, const ui.Size(960, 540));
      const finger = ui.Offset(240, 135);
      final zoomed = view.moved(finger, finger, factor: 2);
      expect(zoomed.toScreen(finger), view.toScreen(finger));
      expect(zoomed.visibleArea, const ScreenArea(240, 135, 960, 540));
      expect(
        zoomed.toView(zoomed.visibleArea!.rect),
        ui.Offset.zero & const ui.Size(960, 540),
      );
      final moved = zoomed.moved(finger, finger + const ui.Offset(100, 0));
      expect(moved.toScreen(finger + const ui.Offset(100, 0)), (480, 270));
      final corner = zoomed.moved(finger, const ui.Offset(5000, 5000));
      expect(corner.visibleArea, const ScreenArea(0, 0, 960, 540));
      expect(zoomed.moved(finger, finger, factor: 0.1).visibleArea, isNull);
    });

    test('stay in the middle when the view gets another size', () {
      final view = ScreenView(_screen, const ui.Size(960, 540))
          .moved(ui.Offset.zero, ui.Offset.zero, factor: 4)
          .moved(const ui.Offset(900, 500), const ui.Offset(480, 270));
      final (x, y) = view.toScreen(const ui.Offset(480, 270));
      final resized = view.resized(const ui.Size(480, 270));
      final (newX, newY) = resized.toScreen(const ui.Offset(240, 135));
      expect(newX, closeTo(x, 1));
      expect(newY, closeTo(y, 1));
    });
  });

  group('the pointer', () {
    late Completer<void> gate;
    late FakeBackend backend;
    late PointerSender pointer;
    final problems = <String>[];

    setUp(() {
      gate = Completer();
      backend = FakeBackend({'screen_pointer': (_) => gate.future});
      problems.clear();
      pointer = PointerSender(backend, onProblem: problems.add);
    });

    List<(int, int, int)> sent() => [
      for (final report in backend.sent('screen_pointer'))
        (report['x'] as int, report['buttons'] as int, report['wheel'] as int),
    ];

    test('skips old movements but no button', () async {
      pointer
        ..send(0, (1, 0), 0)
        ..send(0, (2, 0), 0)
        ..send(0, (3, 0), 0, wheel: 1)
        ..send(0, (4, 0), 0, wheel: 1)
        ..send(0, (5, 0), 1)
        ..send(0, (6, 0), 1)
        ..send(0, (7, 0), 1)
        ..send(0, (7, 0), 0)
        ..send(0, (7, 0), 1)
        ..send(0, (7, 0), 0)
        ..send(0, (8, 0), 0);
      expect(sent(), [(1, 0, 0)]);
      gate.complete();
      await pointer.idle;
      expect(sent().skip(1), [
        (4, 0, 2),
        (5, 1, 0),
        (7, 1, 0),
        (7, 0, 0),
        (7, 1, 0),
        (7, 0, 0),
        (8, 0, 0),
      ]);
    });

    test('lets go of a button after a failure', () async {
      backend.answers['screen_pointer'] = (params) => params['buttons'] == 1
          ? throw const BackendException('not now')
          : null;
      pointer
        ..send(0, (1, 0), 1)
        ..send(0, (2, 0), 1);
      await pointer.idle;
      expect(sent(), [(1, 1, 0), (1, 0, 0)]);
      expect(problems, ['not now']);
    });

    test('forgets what was held on a client that is gone', () async {
      pointer.send(0, (1, 0), 1);
      pointer.reset();
      gate.completeError(const BackendException('gone'));
      await pointer.idle;
      pointer.release();
      expect(sent(), [(1, 1, 0)]);
      expect(problems, isEmpty);
    });
  });

  group('the view', () {
    late FakeBackend backend;
    late RemoteScreen screen;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      backend = FakeBackend(screenAnswers());
      screen = RemoteScreen(
        backend,
        await Settings.load(MemorySecretStore()),
        isPhone: true,
        decode: fakeDecode,
      )..resize(const ui.Size(480, 270), 3);
    });

    Future<void> start() async {
      await screen.start();
      await pumpEventQueue();
      expect(screen.phase, ScreenPhase.running);
      backend.show(emptyPicture(1));
      await pumpEventQueue();
    }

    List<String> methods() => [for (final (name, _) in backend.requests) name];

    test('asks for the primary screen in a size that fits', () async {
      await start();
      expect(backend.sent('screen_start'), [
        {'screen': 0, 'max_width': 960, 'max_height': 810, 'fps': 10},
      ]);
      screen.quality = ScreenQuality.sharp;
      await pumpEventQueue();
      expect(backend.sent('screen_start').last['fps'], 2);
      screen.select(1);
      await pumpEventQueue();
      expect(backend.sent('screen_start').last['screen'], 1);
      expect(screen.screen!.index, 1);
    });

    test('asks for the enlarged part once it stands still', () async {
      await start();
      screen
        ..move(ui.Offset.zero, ui.Offset.zero, factor: 1.5)
        ..move(ui.Offset.zero, ui.Offset.zero, factor: 2);
      await pumpEventQueue();
      expect(backend.sent('screen_start'), hasLength(1));

      final answer = Completer<void>();
      final reply = backend.answers['screen_start']!;
      backend.answers['screen_start'] = (params) async {
        await answer.future;
        return reply(params);
      };
      await Future<void>.delayed(RemoteScreen.settleTime * 1.2);
      expect(backend.sent('screen_start').last['area'], {
        'x': 0,
        'y': 0,
        'width': 640,
        'height': 360,
      });

      // The first picture of the new part can overtake the answer.
      backend.show(ScreenPicture(960, 810, Uint8List(960 * 810 * 4)));
      await pumpEventQueue();
      expect(screen.picture!.image.width, 1);
      expect(screen.picture!.area, const ScreenArea(0, 0, 1920, 1080));
      answer.complete();
      await pumpEventQueue();
      expect(screen.picture!.image.width, 960);
      expect(screen.picture!.area, const ScreenArea(0, 0, 640, 360));
      expect(screen.overview!.image.width, 1);

      screen.point(const ui.Offset(240, 135), 1);
      expect(backend.sent('screen_pointer').last, {
        'screen': 0,
        'x': 320,
        'y': 180,
        'buttons': 1,
        'wheel': 0,
      });
    });

    test('decodes only the newest of the waiting pictures', () async {
      final gate = Completer<void>();
      final decoded = <int>[];
      screen.decode = (picture) async {
        decoded.add(picture.width);
        await gate.future;
        return fakeDecode(picture);
      };
      await screen.start();
      await pumpEventQueue();
      for (var width = 1; width <= 4; width++) {
        backend.show(emptyPicture(width));
      }
      gate.complete();
      await pumpEventQueue();
      expect(decoded, [1, 4]);
      expect(screen.picture!.image.width, 4);
    });

    test('lets go of the button before it stops', () async {
      await start();
      screen.point(const ui.Offset(10, 10), 1);
      screen.pause();
      await pumpEventQueue();
      expect(methods().skip(2), [
        'screen_pointer',
        'screen_pointer',
        'screen_stop',
      ]);
      expect(backend.sent('screen_pointer').last['buttons'], 0);
    });

    test('goes on after a pause only if it was running', () async {
      screen
        ..pause()
        ..resume();
      await pumpEventQueue();
      expect(backend.requests, isEmpty);

      await start();
      screen
        ..pause()
        ..pause()
        ..resume();
      await pumpEventQueue();
      expect(screen.phase, ScreenPhase.running);
      expect(methods(), [
        'screens',
        'screen_start',
        'screen_stop',
        'screens',
        'screen_start',
      ]);

      screen
        ..stop()
        ..pause()
        ..resume();
      expect(screen.phase, ScreenPhase.off);
      await pumpEventQueue();

      await start();
      screen
        ..pause()
        ..lost()
        ..resume();
      expect(screen.phase, ScreenPhase.off);
    });

    test('a start that is still waiting can be stopped', () async {
      backend.answers['screen_start'] = (_) => Completer<Object?>().future;
      await screen.start();
      await pumpEventQueue();
      expect(screen.phase, ScreenPhase.starting);
      screen.stop();
      await pumpEventQueue();
      expect(screen.phase, ScreenPhase.off);
      expect(methods().last, 'screen_stop');
      backend.answers.addAll(screenAnswers());
      await start();
    });

    test('a refusal at the PC is shown', () async {
      backend.answers['screen_start'] = (_) =>
          throw const BackendException('Nobody allowed it.');
      await screen.start();
      await pumpEventQueue();
      expect(screen.phase, ScreenPhase.off);
      expect(screen.problem, 'Nobody allowed it.');
    });

    test('a change that fails ends the view', () async {
      await start();
      backend.answers['screen_start'] = (_) =>
          throw const BackendException('The monitor is gone.');
      screen.select(1);
      await pumpEventQueue();
      expect(screen.phase, ScreenPhase.off);
      expect(screen.problem, 'The monitor is gone.');
    });

    test('a size that is only known after the start is used', () async {
      backend.answers['screens'] = (_) => [
        {...clientScreen(0), 'width': 0, 'height': 0},
      ];
      await start();
      expect(screen.view!.screen, _screen);
    });

    test('takes no input before there is a picture', () async {
      await screen.start();
      await pumpEventQueue();
      screen.point(const ui.Offset(10, 10), 1);
      expect(backend.sent('screen_pointer'), isEmpty);
    });

    test('takes no input while the PC hides its screen', () async {
      await start();
      Map<String, Object?> event({required bool hidden}) => {
        'event': 'screen',
        'pointer': {'x': 5, 'y': 6},
        'bytes_per_second': 1000,
        'frames_per_second': 2,
        'hidden': hidden,
      };
      screen.point(const ui.Offset(10, 10), 1);
      backend.emit(event(hidden: true));
      screen.point(const ui.Offset(20, 10), 1);
      await pumpEventQueue();
      expect(
        [for (final r in backend.sent('screen_pointer')) r['buttons']],
        [1, 0],
      );
      backend.emit(event(hidden: false));
      screen.point(const ui.Offset(20, 10), 0);
      await pumpEventQueue();
      expect(backend.sent('screen_pointer'), hasLength(3));
      expect(screen.clientPointer, const ui.Offset(5, 6));
      backend.emit({'event': 'screen_ended', 'reason': 'Closed at the PC.'});
      expect(screen.problem, 'Closed at the PC.');
    });
  });
}
