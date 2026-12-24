// ignore_for_file: file_names

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_multi_formatter/flutter_multi_formatter.dart';
import 'package:hovering/hovering.dart';
import 'package:nsg_controls/dialog/show_nsg_dialog.dart';
import 'package:nsg_controls/nsg_controls.dart';
import 'package:nsg_controls/widgets/nsg_snackbar.dart';
import 'package:nsg_data/authorize/nsg_login_model.dart';
import 'package:nsg_data/authorize/nsg_login_response.dart';
import 'package:nsg_data/authorize/nsg_social_login_response.dart';
import 'package:nsg_data/nsg_data.dart';
import 'package:nsg_data/password/nsg_login_password_strength.dart';
import 'package:nsg_login/code_repeat_clock.dart';
import 'package:nsg_login/social_login/social_login_exception.dart';
import 'package:nsg_login/password_strength_ui.dart';
import 'package:nsg_login/helpers.dart';
import 'package:nsg_login/messenger_direct_login.dart';
import 'package:nsg_login/messenger_phone_dialog.dart';
import 'package:nsg_login/messenger_phone_flow.dart';
import 'package:nsg_login/nsg_login_params.dart';
import 'package:nsg_login/phone_registration_gate.dart';
import 'package:nsg_login/one_time_code.dart';
import 'package:nsg_login/pages/nsg_login_page/nsg_login_page_new.dart';
import 'package:nsg_login/pages/nsg_login_state.dart';
import 'package:nsg_login/pages/nsg_social_login_widget.dart';
import 'package:nsg_login/social_login/default_login_types/telegram_default_login.dart';
import 'package:nsg_login/social_login/default_login_types/telegram_oauth_wait.dart';
import 'package:nsg_login/social_login/social_login_provider.dart';
import 'package:nsg_login/social_login/social_login_types.dart';
import 'package:url_launcher/url_launcher.dart';

class LoginWidgetNew extends StatefulWidget {
  const LoginWidgetNew(
    this.loginPage,
    this.provider, {
    super.key,
    required this.widgetParams,
    this.initialEmail,
  });

  final NsgLoginPageNew loginPage;
  final NsgDataProvider provider;
  final NsgLoginParams widgetParams;
  final String? initialEmail;

  @override
  State<LoginWidgetNew> createState() => _LoginWidgetNewState();
}

class _LoginWidgetNewState extends State<LoginWidgetNew> {
  late final SocialLoginProvider socialProvider = SocialLoginProvider(
    widget.provider,
  );

  late InputDecoration decor;
  Image? captureImage;
  String phoneNumber = '';
  String email = '';
  String captchaCode = '';
  String securityCode = '';
  bool isCaptchaLoading = false;
  int currentStage = _LoginWidgetNewState.stagePreLogin;
  bool isLoginSuccessfull = false;
  String password = '';
  String newPassword1 = '';
  String newPassword2 = '';
  final PhoneInputFormatter phoneFormatter = PhoneInputFormatter();
  late NsgLoginType loginType;
  int secondsLeft = -1;
  Timer? updateTimer;
  int? _codeRepeatLeft;
  NsgLoginState currentState = NsgLoginState.login;
  bool _loginResultHandled = false;
  bool _closeHandled = false;
  String firebaseToken = '';
  bool _obscureLoginPassword = true;
  bool _obscureNewPassword1 = true;
  bool _obscureNewPassword2 = true;
  bool _telegramRecovery = false;
  bool _passwordCanSkip = false;

  /// Действие, которое ждёт ответ сервера (#6003): `null` — запроса нет.
  /// Пока оно задано, его кнопка показывает прогресс, второй запрос не уходит,
  /// а вкладки и переходы стоят: ответ разбирается по [currentState].
  /// Срок запроса задаёт провайдер, отдельного таймера здесь нет.
  String? _pendingAction;

  /// Канал подтверждения номера в мессенджере. Ждёт человека до пяти минут,
  /// поэтому запирает только кнопки мессенджеров, вход паролем доступен.
  String? _pendingMessenger;
  bool _messengerDialogOpen = false;

  bool get _busy => _pendingAction != null;
  String _telegramRecoveryText = '';

  static int stagePreLogin = 1;

  static const _sendAction = 'send';
  static const _confirmAction = 'confirm';
  static const _savePasswordAction = 'savePassword';

  final _formKey = GlobalKey<FormState>();
  TextEditingController? _captchaController;

  ValueNotifier<PasswordStrength?>? passwordListener;

  /// Индикатор силы пароля создаётся при первом обращении (#4591).
  /// Экран подтверждения открывается и без регистрации: восстановление через
  /// Telegram/MAX ведёт со входа сразу на код и новый пароль. Раньше там стоял
  /// `_passwordStrength`, и каждая перерисовка падала с Null check.
  ValueNotifier<PasswordStrength?> get _passwordStrength =>
      passwordListener ??= ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    email = widget.initialEmail ?? '';
    decor = InputDecoration(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(nsgtheme.borderRadius),
        borderSide: BorderSide(color: nsgtheme.colorTertiary, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(nsgtheme.borderRadius),
        borderSide: BorderSide(color: nsgtheme.colorTertiary, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(nsgtheme.borderRadius),
        borderSide: BorderSide(color: nsgtheme.colorText, width: 1),
      ),
      filled: true,
      fillColor: widget.widgetParams.phoneFieldColor,
      errorStyle: const TextStyle(fontSize: 12),
      hintStyle: TextStyle(color: nsgtheme.colorText.withAlpha(75)),
      alignLabelWithHint: true,
    );
    widget.loginPage.callback.sendDataPressed = () => doSmsRequest(
      context,
      loginType: loginType,
      password: password,
      firebaseToken: firebaseToken,
    );
    if (widget.widgetParams.useEmailLogin) {
      loginType = NsgLoginType.email;
    } else {
      loginType = NsgLoginType.phone;
    }
    refreshCaptcha();
  }

  @override
  void dispose() {
    updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _getBody(context);
  }

  Widget _getBody(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned.fill(child: widget.loginPage.getBackground()),
        Align(
          alignment: Alignment.center,
          child: SingleChildScrollView(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [widget.loginPage.getLogo(), _getContext(context)],
            ),
          ),
        ),
      ],
    );
  }

  Widget _getContext(BuildContext context) {
    if (isLoginSuccessfull && !_loginResultHandled) {
      _loginResultHandled = true;
      Future.delayed(const Duration(milliseconds: 500)).then((_) {
        if (mounted) {
          if (widget.widgetParams.onLogin != null) {
            widget.widgetParams.onLogin!();
          } else {
            NsgNavigator.instance.offAndToPage(widget.widgetParams.mainPage);
          }
        }
      });
    }
    _captchaController ??= TextEditingController();
    return isLoginSuccessfull
        ? getContextSuccessful(context)
        : Form(
            key: _formKey,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
              child: Stack(
                alignment: Alignment.topRight,
                children: [
                  _buildAuthCard(context),
                  if (widget.widgetParams.onClose != null)
                    InkWell(
                      onTap: () {
                        if (_closeHandled) {
                          return;
                        }
                        _closeHandled = true;
                        widget.widgetParams.onClose!();
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(
                          NsgIcons.close,
                          color: nsgtheme.colorPrimary.b100.withAlpha(127),
                          size: 18,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
  }

  Widget _buildAuthCard(BuildContext context) {
    return Container(
      width: widget.widgetParams.cardSize,
      decoration: BoxDecoration(
        color: widget.widgetParams.cardColor ?? nsgtheme.colorMainBack,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: nsgtheme.colorTertiary.withAlpha(120),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: nsgtheme.colorMain.withAlpha(40),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.widgetParams.headerMessageVisible == true)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Text(
                widget.widgetParams.headerMessage,
                style: TextStyle(color: nsgtheme.colorText),
                textAlign: TextAlign.center,
              ),
            ),
          if (widget.widgetParams.usePasswordLogin &&
              currentState != NsgLoginState.verification &&
              currentState != NsgLoginState.setPassword)
            _buildTopTabs(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (currentState == NsgLoginState.login)
                  ..._loginStateWidget(context),
                if (currentState == NsgLoginState.registration)
                  ..._registrationStateWidget(context),
                // Код и новый пароль — одна форма автозаполнения (#3088):
                // система подставляет код из письма/SMS и предлагает сохранить
                // новый пароль, когда группа уходит с экрана.
                if (currentState == NsgLoginState.setPassword)
                  AutofillGroup(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _setPasswordStateWidget(context),
                    ),
                  ),
                if (currentState == NsgLoginState.verification)
                  AutofillGroup(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _verificationStateWidget(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopTabs(BuildContext context) {
    if (!widget.widgetParams.enableRegistration) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Text(
          widget.widgetParams.loginHeaderText,
          style: TextStyle(
            fontSize: nsgtheme.sizeH2,
            color: nsgtheme.colorText,
            fontWeight: FontWeight.w600,
          ),
          textAlign: TextAlign.center,
        ),
      );
    }
    const topRadius = Radius.circular(20);
    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: topRadius,
        topRight: topRadius,
      ),
      child: Material(
        color: nsgtheme.colorSecondary,
        child: Row(
          children: [
            Expanded(
              child: _tabCell(
                label: widget.widgetParams.headerMessageLogin.toUpperCase(),
                selected: currentState == NsgLoginState.login,
                onTap: () {
                  if (currentState != NsgLoginState.login) {
                    setState(() => currentState = NsgLoginState.login);
                  }
                },
              ),
            ),
            Expanded(
              child: _tabCell(
                label: widget.widgetParams.headerMessageRegistration
                    .toUpperCase(),
                selected: currentState == NsgLoginState.registration,
                onTap: () {
                  if (currentState != NsgLoginState.registration) {
                    setState(() {
                      currentState = NsgLoginState.registration;
                      loginType = registrationIdentityType(
                        current: loginType,
                        usePhoneRegistration:
                            widget.widgetParams.usePhoneRegistration,
                        useEmailLogin: widget.widgetParams.useEmailLogin,
                      );
                    });
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabCell({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected
          ? nsgtheme.colorPrimary
          : nsgtheme.colorSecondary, //TODO: Поправить цвета
      child: InkWell(
        onTap: _busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: selected ? nsgtheme.colorBase.b0 : nsgtheme.colorTertiary,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }

  Widget _socialDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Divider(
              height: 1,
              thickness: 1,
              color: nsgtheme.colorTertiary.withAlpha(100),
            ),
          ),
          Container(
            width: 6,
            height: 6,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: nsgtheme.colorTertiary.withAlpha(180),
            ),
          ),
          Expanded(
            child: Divider(
              height: 1,
              thickness: 1,
              color: nsgtheme.colorTertiary.withAlpha(100),
            ),
          ),
        ],
      ),
    );
  }

  /// Один запрос за раз. Кнопка освобождается при любом исходе, ошибка связи
  /// показывается здесь же, после закрытия экрана ничего не меняется.
  Future<void> _runServerAction(
    String action,
    Future<void> Function() request,
  ) async {
    if (_busy) return;
    setState(() => _pendingAction = action);
    try {
      await request();
    } catch (_) {
      if (mounted) {
        widget.widgetParams.showError(
          context,
          widget.widgetParams.textCheckInternet,
        );
      }
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  Widget _progress(Color color) => SizedBox(
    key: const ValueKey('nsgLogin.progress'),
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2, color: color),
  );

  /// [busy] — запрос отправила эта кнопка. [enabled] — своё условие кнопки;
  /// любой запрос экрана выключает её и без него.
  Widget _primaryButton({
    Key? key,
    required VoidCallback onPressed,
    required String text,
    bool busy = false,
    bool enabled = true,
  }) {
    final active = enabled && !_busy;
    return Material(
      key: key,
      color: active || busy
          ? nsgtheme.colorPrimary
          : nsgtheme.colorPrimary.withAlpha(128),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: active ? onPressed : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Подпись остаётся в разметке: высота кнопки не прыгает.
              Opacity(
                opacity: busy ? 0 : 1,
                alwaysIncludeSemantics: true,
                child: Text(
                  text.toUpperCase(),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: nsgtheme.colorBase.b0,
                    fontWeight: FontWeight.bold,
                    fontSize: nsgtheme.sizeL,
                  ),
                ),
              ),
              if (busy) _progress(nsgtheme.colorBase.b0),
            ],
          ),
        ),
      ),
    );
  }

  Widget _link(String text, VoidCallback onTap, {bool busy = false}) {
    final link = InkWell(
      onTap: _busy ? null : onTap,
      child: HoverWidget(
        hoverChild: Text(text, style: TextStyle(color: nsgtheme.colorText)),
        onHover: (_) {},
        child: Text(
          text,
          style: TextStyle(
            color: nsgtheme.colorText,
            decoration: TextDecoration.underline,
            decorationColor: nsgtheme.colorText.withAlpha(200),
          ),
        ),
      ),
    );
    if (!busy) return link;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: link),
        const SizedBox(width: 8),
        _progress(nsgtheme.colorText),
      ],
    );
  }

  Widget _labeledField({required String? label, required Widget field}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null && label.isNotEmpty) ...[
          Text(
            label,
            style: TextStyle(
              fontSize: nsgtheme.sizeM,
              color: nsgtheme.colorText.withAlpha(230),
            ),
          ),
          const SizedBox(height: 6),
        ],
        field,
      ],
    );
  }

  TextStyle get _fieldTextStyle =>
      TextStyle(color: nsgtheme.colorText, fontSize: nsgtheme.sizeL);

  Widget? getcaptchaImage() {
    if (captureImage == null || isCaptchaLoading) {
      return Icon(
        Icons.hourglass_empty,
        color: widget.widgetParams.textColor,
        size: 40,
      );
    }
    return captureImage;
  }

  Future<Image> _loadCaptureImage() async {
    Image image;
    try {
      // getCaptcha отдаёт сырые байты — виджет собираем здесь, в визуальном слое.
      image = Image.memory(await widget.provider.getCaptcha());
    } catch (e) {
      image = Image.asset('assets/images/logo.png', package: 'nsg_login');
    }
    return image;
  }

  void _startCodeRepeatCountdown(double seconds) {
    final whole = seconds.isFinite ? seconds.floor() : 0;
    _codeRepeatLeft = whole < 0 ? 0 : whole;
    if (_codeRepeatLeft == 0) return;
    updateTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        final next = (_codeRepeatLeft ?? 1) - 1;
        _codeRepeatLeft = next < 0 ? 0 : next;
        if (_codeRepeatLeft == 0) timer.cancel();
      });
    });
  }

  void checkRequestSMSanswer(
    BuildContext? context,
    NsgLoginResponse answerCode,
  ) {
    updateTimer?.cancel();
    _codeRepeatLeft = null;

    // Legacy servers use 40300 for both a wrong code and a resend cooldown.
    // Only a code request with an explicit remaining delay is a cooldown.
    final codeAlreadySent =
        currentState == NsgLoginState.registration &&
        answerCode.errorCode == 40300 &&
        answerCode.secondsBeforeRepeat > 0;
    if ((answerCode.errorCode == 0 ||
            answerCode.errorCode == 40201 ||
            codeAlreadySent) &&
        (currentState == NsgLoginState.registration ||
            currentState == NsgLoginState.login)) {
      if (currentState == NsgLoginState.registration ||
          !widget.widgetParams.usePasswordLogin) {
        _telegramRecovery = false;
        currentState = NsgLoginState.verification;
        if (codeAlreadySent) {
          _startCodeRepeatCountdown(answerCode.secondsBeforeRepeat);
        }
      } else {
        isLoginSuccessfull = true;
        // Вход по телефону и паролю завершается ЗДЕСЬ: ниже эта ветка делает
        // return, а вызов reportLoginSuccess стоял после него и был недостижим —
        // событие входа не отправлялось вообще. Внешне ничего не ломалось,
        // потому что в приложение уводит onLogin() из _getContext.
        //
        // errorCode 40201 сюда тоже попадает, но успехом входа не является,
        // поэтому отправляем только на чистом нуле.
        if (answerCode.errorCode == 0) {
          NsgMetrica.reportLoginSuccess('Phone');
        }
      }
      setState(() {});
      if (answerCode.errorCode != 0 && !codeAlreadySent) {
        final errorMessage = widget.widgetParams.errorMessageByStatusCode!(
          answerCode.errorCode,
        );
        widget.widgetParams.showError(context, errorMessage);
      }
      return;
    }
    if (answerCode.errorCode == 0 && widget.widgetParams.usePasswordLogin) {
      NsgMetrica.reportLoginSuccess('Phone');
      if (widget.widgetParams.onLogin != null) {
        widget.widgetParams.onLogin!();
      } else {
        NsgNavigator.instance.offAndToPage(widget.widgetParams.mainPage);
      }
      return;
    }
    if (answerCode.errorCode == 0 && !widget.widgetParams.usePasswordLogin) {
      gotoNextPage(context);
      return;
    }
    var needRefreshCaptcha = false;
    final errorMessage = widget.widgetParams.errorMessageByStatusCode!(
      answerCode.errorCode,
    );
    switch (answerCode.errorCode) {
      case 40102:
      case 40103:
        needRefreshCaptcha = true;
        break;
      default:
        needRefreshCaptcha = false;
    }
    NsgMetrica.reportLoginFailed('Phone', answerCode.toString());
    widget.widgetParams.showError(context, errorMessage);

    if (needRefreshCaptcha) {
      refreshCaptcha();
    }
  }

  void doSmsRequest(
    BuildContext context, {
    NsgLoginType loginType = NsgLoginType.email,
    String? password,
    required String firebaseToken,
  }) {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) {
      return;
    }
    if (currentState == NsgLoginState.registration &&
        phoneRegistrationCodeBlocked(
          loginType: loginType,
          usePhoneRegistration: widget.widgetParams.usePhoneRegistration,
        )) {
      return;
    }

    NsgMetrica.reportLoginStart(loginType.toString());

    if (currentState == NsgLoginState.login &&
        password != null &&
        password != '') {
      captchaCode = password;
    } else {
      captchaCode = '';
    }

    final byPhone = loginType == NsgLoginType.phone;
    final login = byPhone ? phoneNumber : email;
    final code = captchaCode;
    unawaited(
      _runServerAction(_sendAction, () async {
        final answer = widget.widgetParams.usePasswordLogin
            ? await widget.provider.phoneLoginPassword(
                phoneNumber: login,
                securityCode: code,
                loginType: loginType,
              )
            : await widget.provider.phoneLoginRequestSMS(
                phoneNumber: login,
                securityCode: code,
                loginType: loginType,
                firebaseToken: firebaseToken,
              );
        if (!mounted || !context.mounted) return;
        checkRequestSMSanswer(context, answer);
        // Код ушёл на [login]: правка поля за время ожидания не должна
        // подменить адрес, с которым код потом подтверждают.
        if (currentState == NsgLoginState.verification) {
          byPhone ? phoneNumber = login : email = login;
        }
      }),
    );
  }

  void refreshCaptcha() {
    isCaptchaLoading = true;
    if (!widget.widgetParams.useCaptcha) {
      return;
    }
    _loadCaptureImage().then((value) {
      if (!mounted) return;
      setState(() {
        captureImage = value;
        _captchaController!.value = TextEditingValue.empty;
        isCaptchaLoading = false;
        updateTimer?.cancel();
        secondsLeft = 120;
        updateTimer = Timer.periodic(const Duration(seconds: 1), captchaTimer);
      });
    });
  }

  void captchaTimer(Timer timer) {
    if (secondsLeft > 0) {
      setState(() {
        secondsLeft--;
      });
    } else {
      updateTimer?.cancel();
      updateTimer = null;
      refreshCaptcha();
    }
  }

  void gotoNextPage(BuildContext? context) async {}

  Widget getContextSuccessful(BuildContext context) {
    return Center(
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 15),
        color: widget.widgetParams.cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: 250,
                      child: Text(
                        widget.widgetParams.textLoginSuccessful,
                        style: widget.widgetParams.headerMessageStyle,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _stackedInputValidator(
    String? value,
    String? Function(String?)? inner,
  ) {
    if (value != newPassword2) {
      return null;
    }
    if (inner != null) {
      return inner(value);
    }
    return null;
  }

  List<Widget> _loginStateWidget(BuildContext context) {
    return [
      if (widget.widgetParams.useEmailLogin &&
          widget.widgetParams.usePhoneLogin)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  loginType == NsgLoginType.email
                      ? widget.widgetParams.textEnterEmail
                      : widget.widgetParams.textEnterPhone,
                  style: TextStyle(
                    color: nsgtheme.colorText,
                    fontSize: nsgtheme.sizeL,
                  ),
                ),
              ),
              _link(
                loginType == NsgLoginType.email
                    ? widget.widgetParams.textEnterPhone
                    : widget.widgetParams.textEnterEmail,
                () => setState(() {
                  loginType = loginType == NsgLoginType.email
                      ? NsgLoginType.phone
                      : NsgLoginType.email;
                }),
              ),
            ],
          ),
        ),
      if (widget.widgetParams.usePhoneLogin)
        if (loginType == NsgLoginType.phone)
          _labeledField(
            label: null,
            field: TextFormField(
              key: const ValueKey('nsgLogin.login.phone'),
              cursorColor: Theme.of(context).primaryColor,
              keyboardType: TextInputType.phone,
              inputFormatters: [phoneFormatter],
              style: _fieldTextStyle,
              textAlign: TextAlign.start,
              decoration: decor.copyWith(
                hintText: widget.widgetParams.textEnterPhone,
              ),
              initialValue: phoneNumber,
              onChanged: (value) => phoneNumber = value,
              validator: (value) => isPhoneValid(value!)
                  ? null
                  : widget.widgetParams.textEnterCorrectPhone,
            ),
          ),
      if (widget.widgetParams.useEmailLogin)
        if (loginType == NsgLoginType.email)
          _labeledField(
            label: null,
            field: TextFormField(
              key: const ValueKey('nsgLogin.login.email'),
              cursorColor: Theme.of(context).primaryColor,
              keyboardType: TextInputType.emailAddress,
              style: _fieldTextStyle,
              textAlign: TextAlign.start,
              decoration: decor.copyWith(
                hintText: widget.widgetParams.textEnterEmail,
              ),
              initialValue: email,
              onChanged: (value) => email = value,
              validator: (value) => null,
            ),
          ),
      if (widget.widgetParams.usePasswordLogin)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextFormField(
            key: const ValueKey('nsgLogin.login.password'),
            obscureText: _obscureLoginPassword,
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.visiblePassword,
            style: _fieldTextStyle,
            textAlign: TextAlign.start,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterPassword,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureLoginPassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  color: nsgtheme.colorText.withAlpha(160),
                  size: 22,
                ),
                onPressed: () => setState(
                  () => _obscureLoginPassword = !_obscureLoginPassword,
                ),
              ),
            ),
            onChanged: (value) => password = value,
            validator: (value) => value == null || value.isEmpty
                ? tran.password_is_required
                : null,
          ),
        ),
      if (widget.widgetParams.usePasswordLogin &&
          (widget.widgetParams.enableRegistration ||
              kIsWeb ||
              (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS)))
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (widget.widgetParams.enableRegistration) ...[
                _link(
                  "${tran.forgot_password}${widget.widgetParams.enableRegistration ? ' / ${widget.widgetParams.headerMessageRegistration}' : ''}",
                  () {
                    setState(() {
                      currentState = NsgLoginState.registration;
                      loginType = registrationIdentityType(
                        current: loginType,
                        usePhoneRegistration:
                            widget.widgetParams.usePhoneRegistration,
                        useEmailLogin: widget.widgetParams.useEmailLogin,
                      );
                    });
                  },
                ),
              ],
              if (kIsWeb ||
                  (!Platform.isAndroid &&
                      !Platform.isIOS &&
                      !Platform.isMacOS)) ...[
                if (widget.widgetParams.enableRegistration)
                  const SizedBox(height: 8),
                widget.loginPage.getRememberMeCheckbox(),
              ],
            ],
          ),
        )
      else if (kIsWeb ||
          (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Align(
            alignment: Alignment.centerRight,
            child: widget.loginPage.getRememberMeCheckbox(),
          ),
        )
      else
        const SizedBox(height: 10),
      if (widget.widgetParams.beginMessengerPhone != null &&
          widget.widgetParams.requestTelegramRecovery != null &&
          widget.widgetParams.usePhoneLogin &&
          loginType == NsgLoginType.phone)
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: _link(widget.widgetParams.textPhoneRecovery, () {
              unawaited(
                _openMessengerPhoneDialog(
                  context,
                  MessengerPhoneIntent.recovery,
                ),
              );
            }),
          ),
        )
      else if (widget.widgetParams.requestTelegramRecovery != null &&
          widget.widgetParams.usePhoneLogin &&
          loginType == NsgLoginType.phone)
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _link(
                  widget.widgetParams.textTelegramRecovery,
                  () => unawaited(_requestTelegramRecovery(context, 'telegram')),
                  busy: _pendingAction == 'recovery.telegram',
                ),
                _link(
                  widget.widgetParams.textMaxRecovery,
                  () => unawaited(_requestTelegramRecovery(context, 'max')),
                  busy: _pendingAction == 'recovery.max',
                ),
              ],
            ),
          ),
        ),
      if (widget.widgetParams.useCaptcha)
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(width: 160, child: getcaptchaImage()),
            SizedBox(
              height: 50,
              width: 40,
              child: Stack(
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: IconButton(
                      padding: const EdgeInsets.fromLTRB(0, 0, 0, 20),
                      icon: Icon(
                        Icons.cached,
                        color: widget.widgetParams.phoneIconColor,
                        size: widget.widgetParams.buttonSize,
                      ),
                      onPressed: refreshCaptcha,
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Text(
                      secondsLeft.toString(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      if (widget.widgetParams.useCaptcha)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: TextFormField(
            key: const ValueKey('nsgLogin.login.captcha'),
            cursorColor: Theme.of(context).primaryColor,
            controller: _captchaController,
            textAlign: TextAlign.start,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterCaptcha,
            ),
            style: widget.widgetParams.textPhoneField,
            textCapitalization: TextCapitalization.characters,
            onChanged: (value) => captchaCode = value,
            validator: (value) => captchaCode.length == 6
                ? null
                : widget.widgetParams.textEnterCaptcha,
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: _primaryButton(
          text: widget.widgetParams.headerMessageLogin,
          busy: _pendingAction == _sendAction,
          onPressed: () {
            widget.widgetParams.phoneNumber = phoneNumber;
            widget.widgetParams.loginType = loginType;
            doSmsRequest(
              context,
              loginType: loginType,
              password: password,
              firebaseToken: firebaseToken,
            );
          },
        ),
      ),
      if (widget.widgetParams.socialLoginTypes.isNotEmpty) ...[
        _socialDivider(),
        _socialLogin(context),
      ],
    ];
  }

  List<Widget> _registrationStateWidget(BuildContext context) {
    if (passwordListener == null &&
        widget.widgetParams.passwordIndicator != null) {
      passwordListener = ValueNotifier(null);
    }
    final showPhoneRegistration = phoneRegistrationVisible(
      usePhoneLogin: widget.widgetParams.usePhoneLogin,
      usePhoneRegistration: widget.widgetParams.usePhoneRegistration,
    );
    final messengerDialog = widget.widgetParams.beginMessengerPhone != null;
    return [
      if (messengerDialog) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            widget.widgetParams.textMessengerPhoneAccess,
            style: TextStyle(
              color: nsgtheme.colorText,
              fontSize: nsgtheme.sizeM,
              height: 1.35,
            ),
          ),
        ),
        _primaryButton(
          key: const ValueKey('nsgLogin.registration.phoneRegister'),
          text: widget.widgetParams.textPhoneRegistration,
          onPressed: () => unawaited(
            _openMessengerPhoneDialog(context, MessengerPhoneIntent.access),
          ),
        ),
        if (widget.widgetParams.requestTelegramRecovery != null) ...[
          const SizedBox(height: 8),
          _primaryButton(
            key: const ValueKey('nsgLogin.registration.phoneRecover'),
            text: widget.widgetParams.textPhoneRecovery,
            onPressed: () => unawaited(
              _openMessengerPhoneDialog(context, MessengerPhoneIntent.recovery),
            ),
          ),
        ],
        const SizedBox(height: 16),
      ] else if (widget.widgetParams.requestMessengerPhoneAccess != null) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            widget.widgetParams.textMessengerPhoneAccess,
            style: TextStyle(
              color: nsgtheme.colorText,
              fontSize: nsgtheme.sizeM,
              height: 1.35,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            key: const ValueKey('nsgLogin.registration.messengerPhone'),
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.phone,
            inputFormatters: [phoneFormatter],
            style: _fieldTextStyle,
            textAlign: TextAlign.start,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterPhone,
            ),
            initialValue: phoneNumber,
            onChanged: (value) => phoneNumber = value,
            validator: (value) => null,
          ),
        ),
        _primaryButton(
          text: 'Telegram',
          busy: _pendingMessenger == 'telegram',
          enabled: _pendingMessenger == null,
          onPressed: () => unawaited(_messengerAccess(context, 'telegram')),
        ),
        const SizedBox(height: 8),
        _primaryButton(
          text: 'MAX',
          busy: _pendingMessenger == 'max',
          enabled: _pendingMessenger == null,
          onPressed: () => unawaited(_messengerAccess(context, 'max')),
        ),
        const SizedBox(height: 16),
      ],
      if (showPhoneRegistration && widget.widgetParams.useEmailLogin)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  loginType == NsgLoginType.email
                      ? widget.widgetParams.textEnterEmail
                      : widget.widgetParams.textEnterPhone,
                  style: TextStyle(
                    color: nsgtheme.colorText,
                    fontSize: nsgtheme.sizeL,
                  ),
                ),
              ),
              _link(
                loginType == NsgLoginType.email
                    ? widget.widgetParams.textEnterPhone
                    : widget.widgetParams.textEnterEmail,
                () => setState(() {
                  loginType = loginType == NsgLoginType.email
                      ? NsgLoginType.phone
                      : NsgLoginType.email;
                }),
              ),
            ],
          ),
        ),
      if (showPhoneRegistration)
        if (loginType == NsgLoginType.phone)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextFormField(
              key: const ValueKey('nsgLogin.registration.phone'),
              cursorColor: Theme.of(context).primaryColor,
              keyboardType: TextInputType.phone,
              inputFormatters: [phoneFormatter],
              style: _fieldTextStyle,
              textAlign: TextAlign.start,
              decoration: decor.copyWith(
                hintText: widget.widgetParams.textEnterPhone,
              ),
              initialValue: phoneNumber,
              onChanged: (value) => phoneNumber = value,
              validator: (value) => isPhoneValid(value!) && value.length >= 9
                  ? null
                  : widget.widgetParams.textEnterCorrectPhone,
            ),
          ),
      if (widget.widgetParams.useEmailLogin)
        if (loginType == NsgLoginType.email) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextFormField(
              key: const ValueKey('nsgLogin.registration.email'),
              cursorColor: Theme.of(context).primaryColor,
              keyboardType: TextInputType.emailAddress,
              style: _fieldTextStyle,
              textAlign: TextAlign.start,
              decoration: decor.copyWith(
                hintText: widget.widgetParams.textEnterEmail,
              ),
              initialValue: email,
              onChanged: (value) => email = value,
              validator: (value) => null,
            ),
          ),
        ],
      const SizedBox(height: 4),
      _primaryButton(
        text: widget.widgetParams.textSendSms,
        busy: _pendingAction == _sendAction,
        onPressed: () {
          doSmsRequest(
            context,
            firebaseToken: firebaseToken,
            loginType: loginType,
          );
        },
      ),
      if (widget.widgetParams.socialLoginTypes.isNotEmpty) ...[
        _socialDivider(),
        _socialLogin(context),
      ],
    ];
  }

  List<Widget> _verificationStateWidget(BuildContext context) {
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          widget.widgetParams.headerMessageVerification,
          style: widget.widgetParams.headerMessageStyle,
          textAlign: TextAlign.start,
        ),
      ),
      _oneTimeCodeInput(
        hintText: widget.widgetParams.textEnterCode,
        initialValue: securityCode,
        onChanged: (value) => securityCode = value,
        validator: (value) => isNsgLoginCodeComplete(value)
            ? null
            : tran.enter_confirmation_code_from_message,
      ),
      if (_codeRepeatLeft != null) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            tran.code_already_sent_retry_in(
              formatCodeRepeatClock(_codeRepeatLeft!),
            ),
            style:
                widget.widgetParams.descriptionStyle ??
                TextStyle(
                  fontSize: nsgtheme.sizeM,
                  color: nsgtheme.colorText,
                  height: 1.35,
                ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            tran.code_already_sent_try_other_channel,
            style:
                widget.widgetParams.descriptionStyle ??
                TextStyle(
                  fontSize: nsgtheme.sizeM,
                  color: nsgtheme.colorText.withAlpha(180),
                  height: 1.35,
                ),
          ),
        ),
      ] else
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            _telegramRecovery
                ? _telegramRecoveryText
                : loginType == NsgLoginType.email
                ? tran.we_sent_you_the_code_in_a_message_by_email_phone(email)
                : tran.we_sent_you_a_code_via_sms_to_your_phone_number(
                    phoneNumber,
                  ),
            style:
                widget.widgetParams.descriptionStyle ??
                TextStyle(
                  fontSize: nsgtheme.sizeM,
                  color: nsgtheme.colorText.withAlpha(180),
                  height: 1.35,
                ),
          ),
        ),
      if (widget.widgetParams.usePasswordLogin) ...[
        _labeledField(
          label: widget.widgetParams.textEnterNewPassword,
          field: TextFormField(
            key: const ValueKey('nsgLogin.verification.newPassword'),
            autofillHints: nsgNewPasswordAutofillHints,
            obscureText: _obscureNewPassword1,
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.visiblePassword,
            style: _fieldTextStyle,
            textAlign: TextAlign.start,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterNewPassword,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureNewPassword1
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  color: nsgtheme.colorText.withAlpha(160),
                  size: 22,
                ),
                onPressed: () => setState(() {
                  _obscureNewPassword1 = !_obscureNewPassword1;
                }),
              ),
            ),
            initialValue: newPassword1,
            onChanged: (value) {
              if (widget.widgetParams.passwordIndicator != null) {
                _passwordStrength.value =
                    widget.widgetParams.passwordIndicator!(value);
              }
              newPassword1 = value;
            },
            validator: (v) => _stackedInputValidator(
              v,
              widget.widgetParams.passwordValidator,
            ),
          ),
        ),
        const Padding(padding: EdgeInsets.only(bottom: 10)),
        _labeledField(
          label: null,
          field: TextFormField(
            key: const ValueKey('nsgLogin.verification.newPasswordRepeat'),
            autofillHints: nsgNewPasswordAutofillHints,
            obscureText: _obscureNewPassword2,
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.visiblePassword,
            style: _fieldTextStyle,
            textAlign: TextAlign.start,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterPasswordAgain,
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureNewPassword2
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  color: nsgtheme.colorText.withAlpha(160),
                  size: 22,
                ),
                onPressed: () => setState(
                  () => _obscureNewPassword2 = !_obscureNewPassword2,
                ),
              ),
            ),
            initialValue: newPassword2,
            onChanged: (value) => newPassword2 = value,
            validator: (v) => _stackedInputValidator(
              v,
              (x) => x == newPassword1 ? null : tran.passwords_mistmatch,
            ),
          ),
        ),
      ],
      if (widget.widgetParams.usePasswordLogin &&
          widget.widgetParams.passwordIndicator != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 15),
          child: _getIndicator(
            listener: _passwordStrength,
            colors: passwordStrengthColors,
            values: PasswordStrength.values,
            messages: passwordStrengthMessages,
            defaultColor: Colors.blueGrey,
            defaultMessage: tran.password_is_empty,
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: InkWell(
          onTap: _busy
              ? null
              : () {
                  currentState = NsgLoginState.login;
                  _telegramRecovery = false;
                  setState(() {});
                },
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 10),
            child: HoverWidget(
              hoverChild: Text(
                tran.try_another_login_method,
                style: const TextStyle(),
              ),
              onHover: (PointerEnterEvent event) {},
              child: Text(
                tran.try_another_login_method,
                style: const TextStyle(decoration: TextDecoration.underline),
              ),
            ),
          ),
        ),
      ),
      _primaryButton(
        text: widget.widgetParams.textConfirm,
        busy: _pendingAction == _confirmAction,
        onPressed: () {
          setNewPassword(
            context,
            securityCode: securityCode,
            loginType: loginType,
            newPassword: newPassword1,
          );
        },
      ),
    ];
  }

  /// Поле кода подтверждения (#3088): подсказка `oneTimeCode`, цифровая
  /// клавиатура, только цифры и не длиннее кода.
  ///
  /// Ключ стабильный: прежний `GlobalKey()` создавался на каждый build, и любое
  /// `setState` экрана (тот же «показать пароль» по соседству) пересоздавал
  /// поле — фокус и предложенный системой код пропадали.
  ///
  /// Проверка кода раньше шла через общий помощник, где стояло
  /// `if (value != newPassword2) return null` — то есть код не проверялся вовсе,
  /// пока случайно не совпадал с повтором пароля.
  Widget _oneTimeCodeInput({
    String hintText = '',
    String? initialValue,
    void Function(String)? onChanged,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        key: const ValueKey('nsgLogin.verification.code'),
        autofillHints: nsgOneTimeCodeAutofillHints,
        cursorColor: Theme.of(context).primaryColor,
        keyboardType: nsgOneTimeCodeKeyboardType,
        inputFormatters: nsgOneTimeCodeInputFormatters(),
        style: _fieldTextStyle,
        textAlign: TextAlign.start,
        decoration: decor.copyWith(hintText: hintText),
        initialValue: initialValue,
        onChanged: onChanged,
        validator: validator,
      ),
    );
  }

  Widget _getIndicator<T>({
    required ValueNotifier listener,
    required Iterable<T> values,
    required Iterable<Color> colors,
    required Iterable<String> messages,
    String? defaultMessage,
    Color? defaultColor,
  }) {
    return ListenableBuilder(
      listenable: listener,
      builder: (BuildContext context, Widget? child) {
        return Column(
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                color: (() {
                  for (var i = 0; i < values.length; i++) {
                    if (values.elementAt(i) == listener.value) {
                      return colors.elementAt(i);
                    }
                  }
                  return defaultColor ?? Colors.transparent;
                })(),
              ),
              child: SizedBox(width: double.infinity, height: 5, child: child),
            ),
            const SizedBox(height: 5),
            Text(
              (() {
                for (var i = 0; i < values.length; i++) {
                  if (values.elementAt(i) == listener.value) {
                    return messages.elementAt(i);
                  }
                }
                return defaultMessage ?? '';
              })(),
            ),
          ],
        );
      },
    );
  }

  Widget _socialLogin(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: widget.widgetParams.socialLoginTypes.map((i) {
            // #4543: в вебе cookie oauth.telegram.org недоступны, опрос молчит.
            // Кнопка открывает тот же диалог бота, что подтверждение номера.
            // Без колбэков #4376 кнопку не показываем.
            final messengerReady =
                widget.widgetParams.beginMessengerPhone != null &&
                widget.widgetParams.pollMessengerPhone != null;
            if (i is TelegramDefaultAuth) {
              final route = routeTelegramLogin(
                isWeb: kIsWeb,
                messengerReady: messengerReady,
              );
              if (route == TelegramLoginRoute.hidden) {
                return const SizedBox.shrink();
              }
              if (route == TelegramLoginRoute.messengerBot) {
                return _directMessengerButton(context, i, 'telegram');
              }
            }
            if (opensDirectMessengerDialog(
              type: i,
              isWeb: kIsWeb,
              messengerReady: messengerReady,
            )) {
              final channel = directMessengerChannel(i);
              if (channel != null) {
                return _directMessengerButton(context, i, channel);
              }
            }
            Future<void> onSocialTap() async {
              if (_busy) return;
              nsgFutureProgressAndException(
                func: () async {
                  try {
                    final success = await socialProvider.processLogin(
                      i,
                      context: context,
                      onAuthLink: (url) async {
                        // #919 (GT-1754): onAuthLink вызывается ПОСЛЕ async OAuth-флоу —
                        // виджет мог размонтироваться, и тогда MediaQuery.of(context) в
                        // диалоге кидает "Null check operator used on a null value".
                        // Гард на mounted до любого использования context.
                        if (!mounted) return null;
                        NsgSocialLoginResponse? response;
                        if (!kIsWeb) {
                          await showNsgDialog(
                            contentPadding: EdgeInsets.zero,
                            context: context,
                            title: tran.authorization_social(i.socialName),
                            child: SizedBox(
                              width: MediaQuery.of(context).size.width * 0.8,
                              height: MediaQuery.of(context).size.height * 0.6,
                              child: NsgSocialLoginWidget(
                                authUrl: url,
                                onVerify: (res) async {
                                  response = res;
                                },
                              ),
                            ),
                            buttons: const [],
                            showCloseButton: true,
                          );
                        } else {
                          await launchUrl(
                            Uri.parse(url),
                            webOnlyWindowName: '_self',
                          );
                        }
                        if (response != null) {
                          return response!;
                        }
                        return null;
                      },
                    );
                    if (success) {
                      if (widget.widgetParams.onLogin != null) {
                        widget.widgetParams.onLogin!();
                      } else {
                        NsgNavigator.instance.offAndToPage(
                          widget.widgetParams.mainPage,
                        );
                      }
                    }
                  } on NsgSocialLoginException catch (e) {
                    // Штатный отказ: сервер объяснил, почему не пускает (403),
                    // либо связь оборвалась. Показываем человеку сообщение и
                    // останавливаемся — rethrow здесь превращал ожидаемый отказ
                    // в fatal и заваливал трекер (#1594).
                    debugPrint('Social login refused: $e');
                    if (context.mounted) {
                      nsgSnackbar(text: e.message, type: NsgSnarkBarType.error);
                    }
                    if (!e.isExpected) rethrow;
                  } catch (e) {
                    debugPrint('Social login error: $e');
                    if (context.mounted) {
                      nsgSnackbar(
                        text: e.toString(),
                        type: NsgSnarkBarType.error,
                      );
                    }
                    rethrow;
                  }
                },
              );
            }

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SizedBox(
                width: double.infinity,
                child: i.socialLoginButton(onSocialTap),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  MessengerPhoneDialogText get _messengerDialogText => MessengerPhoneDialogText(
    registerTitle: widget.widgetParams.textPhoneRegistration,
    recoveryTitle: widget.widgetParams.textPhoneRecovery,
    steps: widget.widgetParams.textMessengerPhoneSteps,
    recoverySteps: widget.widgetParams.textMessengerPhoneRecoverySteps,
    phoneHint: widget.widgetParams.textEnterPhone,
    invalidPhone: widget.widgetParams.textEnterCorrectPhone,
    waiting: widget.widgetParams.textMessengerPhoneWaiting,
    openAgain: widget.widgetParams.textMessengerPhoneOpenAgain,
    chooseOther: widget.widgetParams.textMessengerPhoneChooseOther,
    cancel: widget.widgetParams.textMessengerPhoneCancel,
    enterCode: widget.widgetParams.textMessengerPhoneEnterCode,
  );

  Widget _directMessengerButton(
    BuildContext context,
    SocialAuthType type,
    String channel,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        width: double.infinity,
        child: type.socialLoginButton(() {
          _openMessengerPhoneDialog(
            context,
            MessengerPhoneIntent.access,
            fixedChannel: channel,
          );
        }),
      ),
    );
  }

  Future<void> _openMessengerPhoneDialog(
    BuildContext context,
    MessengerPhoneIntent intent, {
    String? fixedChannel,
  }) async {
    final begin = widget.widgetParams.beginMessengerPhone;
    final poll = widget.widgetParams.pollMessengerPhone;
    if (begin == null || poll == null) return;
    if (_busy || _messengerDialogOpen) return;
    _messengerDialogOpen = true;
    final outcome = await showDialog<MessengerPhoneDialogOutcome>(
      context: context,
      builder: (_) => MessengerPhoneDialog(
        intent: intent,
        text: _messengerDialogText,
        begin: begin,
        poll: poll,
        recovery: widget.widgetParams.requestTelegramRecovery,
        openUrl: widget.widgetParams.openMessengerUrl,
        errorText: widget.widgetParams.errorMessage,
        fixedChannel: fixedChannel,
        initialPhone: fixedChannel == null ? null : phoneNumber,
      ),
    ).whenComplete(() => _messengerDialogOpen = false);
    if (!context.mounted || outcome == null) return;
    phoneNumber = outcome.phone;
    if (outcome.accessConfirmed) {
      final step = messengerPasswordStep(outcome.passwordState);
      if (step != MessengerPasswordStep.enterApp) {
        setState(() {
          currentState = NsgLoginState.setPassword;
          _passwordCanSkip = step == MessengerPasswordStep.offerPassword;
          newPassword1 = '';
          newPassword2 = '';
        });
        return;
      }
      _enterApp();
      return;
    }
    final message = outcome.recoveryMessage;
    if (message == null) return;
    setState(() {
      _telegramRecovery = true;
      _telegramRecoveryText = message;
      loginType = NsgLoginType.phone;
      currentState = NsgLoginState.verification;
    });
  }

  Future<void> _messengerAccess(BuildContext context, String channel) async {
    final request = widget.widgetParams.requestMessengerPhoneAccess;
    if (request == null || _busy || _pendingMessenger != null) return;
    if (!isPhoneValid(phoneNumber) || phoneNumber.length < 9) {
      widget.widgetParams.showError(
        context,
        widget.widgetParams.textEnterCorrectPhone,
      );
      return;
    }
    setState(() => _pendingMessenger = channel);
    try {
      final code = await request(phoneNumber, channel);
      if (!context.mounted || code == -1) return;
      if (code == 0) {
        widget.widgetParams.eventLoginWidgweClosed?.call(true);
        if (widget.widgetParams.onLogin != null) {
          widget.widgetParams.onLogin!();
        } else {
          NsgNavigator.instance.offAndToPage(widget.widgetParams.mainPage);
        }
        return;
      }
      widget.widgetParams.showError(
        context,
        widget.widgetParams.errorMessage(code),
      );
    } catch (_) {
      if (!context.mounted) return;
      widget.widgetParams.showError(
        context,
        widget.widgetParams.textCheckInternet,
      );
    } finally {
      if (mounted) setState(() => _pendingMessenger = null);
    }
  }

  Future<void> _requestTelegramRecovery(
    BuildContext context,
    String channel,
  ) async {
    final request = widget.widgetParams.requestTelegramRecovery;
    if (request == null || _busy) return;
    if (!isPhoneValid(phoneNumber) || phoneNumber.length < 9) {
      widget.widgetParams.showError(
        context,
        widget.widgetParams.textEnterCorrectPhone,
      );
      return;
    }
    final phone = phoneNumber;
    await _runServerAction('recovery.$channel', () async {
      final result = await request(phone, channel);
      if (!mounted) return;
      setState(() {
        phoneNumber = phone;
        _telegramRecovery = true;
        _telegramRecoveryText = result.message;
        loginType = NsgLoginType.phone;
        currentState = NsgLoginState.verification;
      });
    });
  }

  void _enterApp() {
    widget.widgetParams.eventLoginWidgweClosed?.call(true);
    if (widget.widgetParams.onLogin != null) {
      widget.widgetParams.onLogin!();
    } else {
      NsgNavigator.instance.offAndToPage(widget.widgetParams.mainPage);
    }
  }

  List<Widget> _setPasswordStateWidget(BuildContext context) {
    final text = widget.widgetParams;
    if (passwordListener == null && text.passwordIndicator != null) {
      passwordListener = ValueNotifier(null);
    }
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          _passwordCanSkip
              ? text.textMessengerPhoneSetPassword
              : text.textMessengerPhoneCreatePassword,
          style: text.headerMessageStyle,
          textAlign: TextAlign.start,
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text.textMessengerPhonePasswordHint),
      ),
      _labeledField(
        label: text.textEnterNewPassword,
        field: TextFormField(
          key: const ValueKey('nsgLogin.setPassword.newPassword'),
          autofillHints: nsgNewPasswordAutofillHints,
          obscureText: _obscureNewPassword1,
          cursorColor: Theme.of(context).primaryColor,
          keyboardType: TextInputType.visiblePassword,
          style: _fieldTextStyle,
          textAlign: TextAlign.start,
          decoration: decor.copyWith(hintText: text.textEnterNewPassword),
          initialValue: newPassword1,
          onChanged: (value) {
            if (text.passwordIndicator != null) {
              _passwordStrength.value = text.passwordIndicator!(value);
            }
            newPassword1 = value;
          },
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return text.textEnterNewPassword;
            }
            return text.passwordValidator?.call(value);
          },
        ),
      ),
      const Padding(padding: EdgeInsets.only(bottom: 10)),
      _labeledField(
        label: null,
        field: TextFormField(
          key: const ValueKey('nsgLogin.setPassword.newPasswordRepeat'),
          autofillHints: nsgNewPasswordAutofillHints,
          obscureText: _obscureNewPassword2,
          cursorColor: Theme.of(context).primaryColor,
          keyboardType: TextInputType.visiblePassword,
          style: _fieldTextStyle,
          textAlign: TextAlign.start,
          decoration: decor.copyWith(hintText: text.textEnterPasswordAgain),
          initialValue: newPassword2,
          onChanged: (value) => newPassword2 = value,
          validator: (value) =>
              value == newPassword1 ? null : tran.passwords_mistmatch,
        ),
      ),
      if (text.usePasswordLogin && text.passwordIndicator != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 15),
          child: _getIndicator(
            listener: _passwordStrength,
            colors: passwordStrengthColors,
            values: PasswordStrength.values,
            messages: passwordStrengthMessages,
            defaultColor: Colors.blueGrey,
            defaultMessage: tran.password_is_empty,
          ),
        ),
      if (_passwordCanSkip)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextButton(
            key: const ValueKey('nsgLogin.setPassword.later'),
            onPressed: _busy ? null : _enterApp,
            child: Text(text.textMessengerPhonePasswordLater),
          ),
        ),
      _primaryButton(
        text: text.textConfirm,
        busy: _pendingAction == _savePasswordAction,
        onPressed: _saveMessengerPassword,
      ),
    ];
  }

  Future<void> _saveMessengerPassword() async {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) return;
    final set = widget.widgetParams.setMessengerPassword;
    if (set == null) {
      widget.widgetParams.showError(
        context,
        widget.widgetParams.textMessengerPhonePasswordFailed,
      );
      return;
    }
    await _runServerAction(_savePasswordAction, () async {
      final code = await set(newPassword1);
      if (!mounted) return;
      if (code == 0) {
        _enterApp();
        return;
      }
      widget.widgetParams.showError(
        context,
        widget.widgetParams.textMessengerPhonePasswordFailed,
      );
    });
  }

  void setNewPassword(
    BuildContext context, {
    required String securityCode,
    required NsgLoginType loginType,
    required String newPassword,
  }) {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) {
      return;
    }
    unawaited(
      _runServerAction(_confirmAction, () async {
        final answer = await widget.provider.phoneLogin(
          phoneNumber: loginType == NsgLoginType.phone ? phoneNumber : email,
          securityCode: securityCode,
          register: true,
          newPassword: newPassword,
        );
        if (!mounted || !context.mounted) return;
        checkRequestNewPasswordanswer(context, answer);
      }),
    );
  }

  void checkRequestNewPasswordanswer(
    BuildContext? context,
    NsgLoginResponse answerCode,
  ) {
    updateTimer?.cancel();
    if (answerCode.errorCode == 0) {
      NsgMetrica.reportLoginSuccess('Phone');
      widget.widgetParams.eventLoginWidgweClosed?.call(true);
      if (widget.widgetParams.onLogin != null) {
        widget.widgetParams.onLogin!();
      } else {
        NsgNavigator.instance.offAndToPage(widget.widgetParams.mainPage);
      }
      return;
    }
    if (_codeRepeatLeft != null) {
      setState(() => _codeRepeatLeft = null);
    }
    final errorMessage = widget.widgetParams.errorMessageByStatusCode!(
      answerCode.errorCode,
    );
    NsgMetrica.reportLoginFailed('Phone', answerCode.toString());
    widget.widgetParams.showError(context, errorMessage);
  }
}
