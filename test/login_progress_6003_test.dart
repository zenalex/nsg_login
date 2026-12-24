import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:nsg_data/authorize/nsg_login_model.dart';
import 'package:nsg_data/authorize/nsg_login_response.dart';
import 'package:nsg_data/nsg_data.dart';
import 'package:nsg_data/password/nsg_login_password_strength.dart';
import 'package:nsg_login/l10n/nsg_login_localizations.dart';
import 'package:nsg_login/messenger_phone_flow.dart';
import 'package:nsg_login/nsg_login_params.dart';
import 'package:nsg_login/pages/nsg_login_page.dart' as legacy;
import 'package:nsg_login/pages/nsg_login_page/nsg_login_page_new.dart';

/// Каждый запрос висит, пока тест сам не ответит.
class _Provider extends NsgDataProvider {
  _Provider()
    : super(
        applicationName: 'progress-test',
        applicationVersion: '0',
        firebaseToken: '',
        availableServers: NsgServerParams({
          'https://example.invalid': 'test',
        }, 'https://example.invalid'),
      );

  final sent = <String>[];
  final confirmed = <String>[];
  var answer = Completer<NsgLoginResponse>();

  Future<NsgLoginResponse> _wait() {
    answer = Completer<NsgLoginResponse>();
    return answer.future;
  }

  @override
  Future<NsgLoginResponse> phoneLoginPassword({
    required String phoneNumber,
    required String securityCode,
    NsgLoginType? loginType,
  }) {
    sent.add('$phoneNumber|$securityCode');
    return _wait();
  }

  @override
  Future<NsgLoginResponse> phoneLogin({
    required String phoneNumber,
    required String securityCode,
    bool? register,
    String? newPassword,
    NsgLoginType? loginType,
    String? firebaseToken,
  }) {
    confirmed.add('$phoneNumber|$securityCode');
    return _wait();
  }
}

class _Params extends NsgLoginParams {
  _Params({
    super.usePhoneLogin = false,
    super.useEmailLogin = true,
    super.requestTelegramRecovery,
    super.requestMessengerPhoneAccess,
    super.beginMessengerPhone,
    super.pollMessengerPhone,
    super.setMessengerPassword,
    this.entered,
  }) : super(
         useCaptcha: false,
         usePasswordLogin: true,
         headerMessageLogin: 'Sign in',
         headerMessageRegistration: 'Register',
         textSendSms: 'Send code',
         textEnterCode: 'Code',
         textEnterPassword: 'Password',
         textEnterNewPassword: 'New password',
         textEnterPasswordAgain: 'Repeat password',
         textConfirm: 'Confirm',
         textCheckInternet: 'offline',
         passwordIndicator: (_) => PasswordStrength.strong,
         errorMessageByStatusCode: (code) => 'status:$code',
       );

  final VoidCallback? entered;

  @override
  VoidCallback? get onLogin => entered;

  final errors = <String>[];

  @override
  void showError(BuildContext? context, String message, {int delayed = 5}) {
    errors.add(message);
  }
}

final _progress = find.byKey(const ValueKey('nsgLogin.progress'));

void main() {
  tearDown(Get.reset);

  Future<dynamic> mount(
    WidgetTester tester,
    _Provider provider,
    _Params params, {
    bool modern = true,
  }) async {
    final dynamic page = modern
        ? NsgLoginPageNew(
            provider,
            initialEmail: 'a@example.invalid',
            widgetParams: () => params,
          )
        : legacy.NsgLoginPage(
            provider,
            initialEmail: 'a@example.invalid',
            widgetParams: () => params,
          );
    await tester.pumpWidget(
      GetMaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: NsgLoginLocalizations.localizationsDelegates,
        supportedLocales: NsgLoginLocalizations.supportedLocales,
        home: page as Widget,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    return page;
  }

  /// Два касания без кадра между ними: второе приходит на ту же кнопку.
  Future<void> doubleTap(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    final at = tester.getCenter(button);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await tester.pump();
  }

  Future<void> openRegistration(WidgetTester tester) async {
    await tester.tap(find.text('REGISTER').first);
    await tester.pump();
  }

  Finder field(String hint) => find.widgetWithText(TextFormField, hint);
  EditableTextState editable(WidgetTester tester, String hint) =>
      tester.state<EditableTextState>(
        find.descendant(of: field(hint), matching: find.byType(EditableText)),
      );

  for (final modern in [true, false]) {
    final variant = modern ? 'current' : 'legacy';

    testWidgets('$variant: вход паролем — один запрос и прогресс до ответа', (
      tester,
    ) async {
      final provider = _Provider();
      final params = _Params();
      final page = await mount(tester, provider, params, modern: modern);
      await tester.enterText(field('Password'), 'secret-1');
      final before = editable(tester, 'Password');
      expect(_progress, findsNothing);

      await doubleTap(tester, find.text('SIGN IN').last);
      page.sendData();
      await tester.pump(const Duration(seconds: 30));
      expect(provider.sent, ['a@example.invalid|secret-1']);
      expect(_progress, findsOneWidget);
      expect(editable(tester, 'Password'), same(before));

      provider.answer.complete(
        NsgLoginResponse(errorCode: 40304, isError: true),
      );
      await tester.pump();
      await tester.pump();
      expect(params.errors, ['status:40304']);
      expect(_progress, findsNothing);
      expect(before.widget.controller.text, 'secret-1');

      page.sendData();
      await tester.pump();
      expect(provider.sent, hasLength(2));
      provider.answer.complete(NsgLoginResponse(errorCode: 40304));
      await tester.pump();
    });

    testWidgets('$variant: обрыв связи освобождает «Отправить код»', (
      tester,
    ) async {
      final provider = _Provider();
      final params = _Params();
      await mount(tester, provider, params, modern: modern);
      await openRegistration(tester);
      await doubleTap(tester, find.text('SEND CODE'));
      expect(provider.sent, hasLength(1));
      expect(_progress, findsOneWidget);

      // Переход на «Вход» во время запроса превратил бы «код отправлен»
      // в «вход выполнен»: ответ разбирается по текущему шагу.
      await tester.tap(find.text('SIGN IN').first, warnIfMissed: false);
      await tester.pump();
      expect(field('Password'), findsNothing);

      provider.answer.completeError(TimeoutException('receive'));
      await tester.pump();
      await tester.pump();
      expect(params.errors, ['offline']);
      expect(_progress, findsNothing);

      await tester.tap(find.text('SEND CODE'));
      await tester.pump();
      expect(provider.sent, hasLength(2));
      provider.answer.complete(NsgLoginResponse(errorCode: 0));
      await tester.pump();
      await tester.pump();
      expect(field('Code'), findsOneWidget);
      expect(_progress, findsNothing);
    });

    testWidgets('$variant: код подтверждают с адресом, на который он ушёл', (
      tester,
    ) async {
      final provider = _Provider();
      final params = _Params();
      await mount(tester, provider, params, modern: modern);
      await openRegistration(tester);
      await tester.tap(find.text('SEND CODE'));
      await tester.pump();
      await tester.enterText(
        find.byType(TextFormField).first,
        'b@example.invalid',
      );
      provider.answer.complete(NsgLoginResponse(errorCode: 0));
      await tester.pump();
      await tester.pump();

      await tester.enterText(field('Code'), '123456');
      await tester.enterText(field('New password'), 'Example-password-1');
      await tester.enterText(field('Repeat password'), 'Example-password-1');
      final code = editable(tester, 'Code');
      await doubleTap(tester, find.text('CONFIRM'));
      expect(provider.confirmed, ['a@example.invalid|123456']);
      expect(_progress, findsOneWidget);

      provider.answer.complete(
        NsgLoginResponse(errorCode: 40300, isError: true),
      );
      await tester.pump();
      await tester.pump();
      expect(params.errors, ['status:40300']);
      expect(_progress, findsNothing);
      expect(editable(tester, 'Code'), same(code));
      expect(code.widget.controller.text, '123456');
    });

    for (final failed in [false, true]) {
      testWidgets(
        '$variant: ответ после закрытия экрана ничего не меняет (сбой: $failed)',
        (tester) async {
          var entered = 0;
          final provider = _Provider();
          final params = _Params(entered: () => entered++);
          await mount(tester, provider, params, modern: modern);
          await openRegistration(tester);
          await tester.tap(find.text('SEND CODE'));
          await tester.pump();
          await tester.pumpWidget(const SizedBox.shrink());
          failed
              ? provider.answer.completeError(TimeoutException('receive'))
              : provider.answer.complete(NsgLoginResponse(errorCode: 0));
          await tester.pump(const Duration(seconds: 1));
          expect(entered, 0);
          expect(params.errors, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('восстановление через мессенджер — один запрос и прогресс', (
    tester,
  ) async {
    final channels = <String>[];
    var reply = Completer<MessengerPhoneRecoveryResult>();
    final params = _Params(
      usePhoneLogin: true,
      useEmailLogin: false,
      requestTelegramRecovery: (phone, channel) {
        channels.add(channel);
        reply = Completer<MessengerPhoneRecoveryResult>();
        return reply.future;
      },
    );
    await mount(tester, _Provider(), params);
    await tester.enterText(find.byType(TextFormField).first, '+79990000000');
    final telegram = find.text(params.textTelegramRecovery).first;
    await doubleTap(tester, telegram);
    await tester.tap(
      find.text(params.textMaxRecovery).first,
      warnIfMissed: false,
    );
    await tester.pump();
    expect(channels, ['telegram']);
    expect(_progress, findsOneWidget);

    reply.completeError(StateError('refused'));
    await tester.pump();
    await tester.pump();
    expect(params.errors, ['offline']);
    expect(_progress, findsNothing);

    await tester.tap(find.text(params.textMaxRecovery).first);
    await tester.pump();
    reply.complete(const MessengerPhoneRecoveryResult('sent'));
    await tester.pump();
    await tester.pump();
    expect(channels, ['telegram', 'max']);
    expect(field('Code'), findsOneWidget);
    expect(find.text('sent'), findsOneWidget);
    expect(_progress, findsNothing);
  });

  testWidgets('ожидание мессенджера не запирает вход паролем', (tester) async {
    final channels = <String>[];
    final reply = Completer<int>();
    final params = _Params(
      usePhoneLogin: true,
      useEmailLogin: false,
      requestMessengerPhoneAccess: (phone, channel) {
        channels.add(channel);
        return reply.future;
      },
    );
    await mount(tester, _Provider(), params);
    await openRegistration(tester);
    await tester.enterText(
      find.byKey(const ValueKey('nsgLogin.registration.messengerPhone')),
      '+79990000000',
    );
    await doubleTap(tester, find.text('TELEGRAM'));
    await tester.tap(find.text('MAX'), warnIfMissed: false);
    await tester.pump();
    expect(channels, ['telegram']);
    expect(_progress, findsOneWidget);

    await tester.tap(find.text('SIGN IN').first);
    await tester.pump();
    expect(field('Password'), findsOneWidget);
    reply.complete(-1);
    await tester.pump();
    expect(params.errors, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('новый пароль после мессенджера сохраняется один раз', (
    tester,
  ) async {
    var saves = 0;
    var entered = 0;
    var reply = Completer<int>();
    final params = _Params(
      usePhoneLogin: true,
      useEmailLogin: false,
      entered: () => entered++,
      beginMessengerPhone: (_, _) async => const MessengerPhoneBeginResult(
        errorCode: 0,
        url: 'https://t.me/test_bot?start=x',
        payload: 'p',
      ),
      pollMessengerPhone: (_, _) async => const MessengerPhonePollResult(
        confirmed: true,
        token: 't',
        passwordState: 'missing',
      ),
      setMessengerPassword: (_) {
        saves++;
        reply = Completer<int>();
        return reply.future;
      },
    );
    await mount(tester, _Provider(), params);
    await openRegistration(tester);

    // Двойное нажатие открывает одно окно.
    await doubleTap(
      tester,
      find.byKey(const ValueKey('nsgLogin.registration.phoneRegister')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('messengerPhone.dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('messengerPhone.phone')),
      '+79990000000',
    );
    await tester.tap(find.byKey(const ValueKey('messengerPhone.telegram')));
    await tester.pumpAndSettle();

    await tester.enterText(field('New password'), 'Example-password-1');
    await tester.enterText(field('Repeat password'), 'Example-password-1');
    await doubleTap(tester, find.text('CONFIRM'));
    expect(saves, 1);
    expect(_progress, findsOneWidget);
    reply.completeError(TimeoutException('receive'));
    await tester.pump();
    await tester.pump();
    expect(params.errors, ['offline']);
    expect(_progress, findsNothing);

    await tester.tap(find.text('CONFIRM'));
    await tester.pump();
    reply.complete(0);
    await tester.pump();
    expect(saves, 2);
    expect(entered, 1);
  });
}
