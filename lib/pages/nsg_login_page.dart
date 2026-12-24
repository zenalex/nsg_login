// ignore_for_file: file_names

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_multi_formatter/flutter_multi_formatter.dart';
import 'package:hovering/hovering.dart';
import 'package:nsg_controls/nsg_controls.dart';
import 'package:nsg_data/authorize/nsg_login_model.dart';
import 'package:nsg_data/authorize/nsg_login_response.dart';
import 'package:nsg_data/authorize/nsg_social_login_response.dart';
import 'package:nsg_data/nsg_data.dart';
import 'package:nsg_data/password/nsg_login_password_strength.dart';
import 'package:nsg_login/code_repeat_clock.dart';
import 'package:nsg_login/password_strength_ui.dart';
import 'package:nsg_login/helpers.dart';
import 'package:nsg_login/l10n/nsg_login_localizations.dart';
import 'package:nsg_login/main_login/main_login_type.dart';
import 'package:nsg_login/nsg_login_params.dart';
import 'package:nsg_login/phone_registration_gate.dart';
import 'package:nsg_login/one_time_code.dart';
import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:nsg_login/pages/nsg_login_state.dart';
import 'package:nsg_controls/dialog/show_nsg_dialog.dart';
import 'package:nsg_controls/widgets/nsg_snackbar.dart';
import 'package:nsg_login/pages/nsg_social_login_widget.dart';
import 'package:nsg_login/social_login/social_login_provider.dart';
import 'package:url_launcher/url_launcher.dart';

class NsgLoginPage extends StatelessWidget {
  final NsgDataProvider provider;
  final NsgLoginParams Function() widgetParams;
  final String? initialEmail;

  //final NsgLoginType loginType;
  NsgLoginPage(
    this.provider, {
    super.key,
    required this.widgetParams,
    this.initialEmail,
    //this.loginType = NsgLoginType.phone
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: (widgetParams().appbar ?? false) ? getAppBar(context) : null,
      //backgroundColor: Colors.white,
      body: Container(
        decoration: BoxDecoration(color: nsgtheme.colorMain.withAlpha(25)),
        child: LoginWidget(
          this,
          provider,
          widgetParams: widgetParams(),
          initialEmail: initialEmail,
        ),
      ),
    );
  }

  AppBar getAppBar(BuildContext context) {
    return AppBar(title: const Text(''), centerTitle: true);
  }

  Widget getLogo() {
    var logo = const Image(
      image: AssetImage('assets/images/logo.png', package: 'nsg_login'),
      width: 140.0,
      height: 140.0,
      alignment: Alignment.center,
    );
    return logo;
  }

  Widget getRememberMeCheckbox() {
    bool initialValue = provider.saveToken;
    var checkbox = NsgCheckBox(
      checkColor: nsgtheme.colorText,
      toggleInside: true,
      simple: true,
      margin: EdgeInsets.zero,
      label: widgetParams().textRememberUser,
      onPressed: (currentValue) {
        provider.saveToken = currentValue;
      },
      value: initialValue,
    );
    return checkbox;
  }

  Widget getBackground() {
    Widget background = const SizedBox();
    return background;
  }

  final callback = CallbackFunctionClass();
  void sendData() {
    callback.sendData();
  }
}

class CallbackFunctionClass {
  void Function()? sendDataPressed;

  void sendData() {
    if (sendDataPressed != null) {
      sendDataPressed!();
    }
  }
}

class LoginWidget extends StatefulWidget {
  @override
  LoginWidgetState createState() => LoginWidgetState();

  final NsgLoginPage loginPage;
  final NsgLoginParams widgetParams;
  final NsgDataProvider provider;
  final String? initialEmail;
  const LoginWidget(
    this.loginPage,
    this.provider, {
    super.key,
    required this.widgetParams,
    this.initialEmail,
  });
}

class LoginWidgetState extends State<LoginWidget> {
  late SocialLoginProvider socialProvider = SocialLoginProvider(
    widget.provider,
  );

  InputDecoration decor = const InputDecoration();
  Image? captureImage;
  String phoneNumber = '';
  String email = '';
  String captchaCode = '';
  String securityCode = '';
  bool isCaptchaLoading = false;
  int currentStage = LoginWidgetState.stagePreLogin;
  bool isLoginSuccessfull = false;
  String password = '';
  String newPassword1 = '';
  String newPassword2 = '';
  PhoneInputFormatter phoneFormatter = PhoneInputFormatter();
  late NsgLoginType loginType;
  //Осталось секунд до автообновления капчи. Если -1, то капча еще не получена
  //и таймер запускать нет смысла
  int secondsLeft = -1;
  //таймер, запускаемый по факту получения капчи. С автообновлением капчи через 2 минуты
  Timer? updateTimer;
  int? _codeRepeatLeft;
  NsgLoginState currentState = NsgLoginState.login;
  bool _loginResultHandled = false;
  bool _closeHandled = false;

  /// Запрос к серверу в пути (#6003). Отдельный слушатель, а не setState:
  /// перерисовываются только кнопки, поля ввода не трогаются.
  final _pending = ValueNotifier<bool>(false);

  ///Текст ошибки под полем ввода проверочного кода.
  ///Снекбар (nsgSnackbar → Flushbar) — единственный канал показа ошибки, и он
  ///молча теряется в нескольких случаях: overlay ещё/уже не смонтирован,
  ///show() бросил исключение (оно гасится), сообщение успело исчезнуть по
  ///таймауту. Для «код неверный» это выглядит как «нажал — ничего не
  ///произошло», поэтому дублируем ошибку прямо в форме — она не зависит от
  ///overlay и остаётся на экране до следующей попытки.
  String _verificationError = '';

  //TODO_FUTURE: заполнять токен!!!
  String firebaseToken = '';

  ///Get captcha and send request for SMS
  ///This is first stage of authorization
  static int stagePreLogin = 1;

  @override
  void initState() {
    super.initState();
    email = widget.initialEmail ?? '';
    decor = InputDecoration(
      contentPadding: const EdgeInsets.all(10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(nsgtheme.borderRadius),
        borderSide: BorderSide(color: nsgtheme.colorTertiary, width: 1.0),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(nsgtheme.borderRadius),
        borderSide: BorderSide(color: nsgtheme.colorTertiary, width: 1.0),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(nsgtheme.borderRadius),
        borderSide: BorderSide(color: nsgtheme.colorText, width: 1.0),
      ),
      filled: true,
      fillColor: widget.widgetParams.phoneFieldColor,
      errorStyle: const TextStyle(fontSize: 12),
      hintStyle: TextStyle(color: nsgtheme.colorText.withAlpha(75)),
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
    if (updateTimer != null) {
      updateTimer!.cancel();
    }
    _pending.dispose();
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
              children: [
                Container(child: widget.loginPage.getLogo()),
                Container(child: _getContext(context)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  final _formKey = GlobalKey<FormState>();
  TextEditingController? _captchaController;
  Widget _getContext(BuildContext context) {
    if (isLoginSuccessfull && !_loginResultHandled) {
      _loginResultHandled = true;
      Future.delayed(const Duration(milliseconds: 500)).then((e) {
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
              padding: const EdgeInsets.symmetric(
                horizontal: 15.0,
                vertical: 5.0,
              ),
              child: Stack(
                alignment: Alignment.topRight,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: nsgtheme.colorMainBack,
                      borderRadius: const BorderRadius.all(Radius.circular(10)),
                    ),
                    padding: const EdgeInsets.all(15.0),
                    width: widget.widgetParams.cardSize,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: <Widget>[
                              widget.widgetParams.headerMessageVisible == true
                                  ? Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 10,
                                      ),
                                      child: Text(
                                        widget.widgetParams.headerMessage,
                                        style: TextStyle(
                                          color: nsgtheme.colorText,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    )
                                  : const SizedBox(),
                              //Кнопки LOGIN, REGISTRATION
                              //Для этапа ввода нового пароля отключаем их
                              if (widget.widgetParams.usePasswordLogin &&
                                  currentState != NsgLoginState.verification)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!widget
                                          .widgetParams
                                          .enableRegistration)
                                        Text(
                                          widget.widgetParams.loginHeaderText,
                                          style: TextStyle(
                                            fontSize: nsgtheme.sizeH2,
                                            color: nsgtheme.colorText,
                                          ),
                                        ),
                                      if (widget
                                          .widgetParams
                                          .enableRegistration)
                                        Flexible(
                                          child: NsgButton(
                                            borderRadius: 0,
                                            color:
                                                currentState ==
                                                    NsgLoginState.login
                                                ? nsgtheme.colorBase.b0
                                                : nsgtheme.colorTertiary,
                                            backColor:
                                                currentState ==
                                                    NsgLoginState.login
                                                ? nsgtheme.colorPrimary
                                                : nsgtheme.colorSecondary,
                                            onPressed: () {
                                              if (_pending.value) return;
                                              currentState =
                                                  NsgLoginState.login;
                                              setState(() {});
                                            },
                                            text: widget
                                                .widgetParams
                                                .headerMessageLogin
                                                .toUpperCase(),
                                          ),
                                        ),

                                      if (widget
                                          .widgetParams
                                          .enableRegistration)
                                        Flexible(
                                          child: NsgButton(
                                            borderRadius: 0,
                                            color:
                                                currentState ==
                                                    NsgLoginState.registration
                                                ? nsgtheme.colorBase.b0
                                                : nsgtheme.colorTertiary,
                                            backColor:
                                                currentState ==
                                                    NsgLoginState.registration
                                                ? nsgtheme.colorPrimary
                                                : nsgtheme.colorSecondary,
                                            onPressed: () {
                                              if (_pending.value) return;
                                              currentState =
                                                  NsgLoginState.registration;
                                              setState(() {});
                                            },
                                            text: widget
                                                .widgetParams
                                                .headerMessageRegistration
                                                .toUpperCase(),
                                          ),
                                        ),

                                      //    Text(
                                      //   widget.widgetParams.headerMessageLogin,
                                      //   style: widget.widgetParams.headerMessageStyle,
                                      //   textAlign: TextAlign.center,
                                      // ),
                                    ],
                                  ),
                                ),
                              const Padding(
                                padding: EdgeInsets.only(bottom: 10),
                              ),
                              if (currentState == NsgLoginState.login)
                                ..._loginStateWidget(),
                              if (currentState == NsgLoginState.registration)
                                ..._registrationStateWidget(),
                              // Код и новый пароль — одна форма автозаполнения (#3088).
                              if (currentState == NsgLoginState.verification)
                                AutofillGroup(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: _verificationStateWidget(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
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
                        padding: const EdgeInsets.all(5.0),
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

  Widget? getcaptchaImage() {
    if (captureImage == null || isCaptchaLoading) {
      return Icon(
        Icons.hourglass_empty,
        color: widget.widgetParams.textColor,
        size: 40.0,
      );
    }
    return captureImage;
  }

  ///Get captcha from server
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
    if (updateTimer != null) {
      updateTimer!.cancel();
    }
    _codeRepeatLeft = null;

    // Legacy servers reuse 40300 for the resend cooldown. It is not a
    // failed verification when requesting a code with a remaining delay.
    final codeAlreadySent =
        currentState == NsgLoginState.registration &&
        answerCode.errorCode == 40300 &&
        answerCode.secondsBeforeRepeat > 0;
    //0 - успешно, 40201 - смс отправлено ранее. И в том и другом случае, переходим на экран ввода кода подтверждения
    if ((answerCode.errorCode == 0 ||
            answerCode.errorCode == 40201 ||
            codeAlreadySent) &&
        (currentState == NsgLoginState.registration ||
            currentState == NsgLoginState.login)) {
      if (currentState == NsgLoginState.registration ||
          !widget.widgetParams.usePasswordLogin) {
        currentState = NsgLoginState.verification;
        if (codeAlreadySent) {
          _startCodeRepeatCountdown(answerCode.secondsBeforeRepeat);
        }
      } else {
        isLoginSuccessfull = true;
      }
      setState(() {});
      //Если мы перешли на экран с ошибкой смс уже отправлено, выводим ошибку на экран после перехода на страницу подтверждения
      if (answerCode.errorCode != 0 && !codeAlreadySent) {
        var errorMessage = widget.widgetParams.errorMessageByStatusCode!(
          answerCode.errorCode,
        );
        widget.widgetParams.showError(context, errorMessage);
        // widget.widgetParams.showError(context, answerCode.errorMessage);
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
    var errorMessage = widget.widgetParams.errorMessageByStatusCode!(
      answerCode.errorCode,
    );
    switch (answerCode.errorCode) {
      case 40102:
        needRefreshCaptcha = true;
        break;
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
    } else {}
  }

  /// Один запрос за раз; кнопка освобождается при любом исходе.
  Future<void> _runServerAction(Future<void> Function() request) async {
    if (_pending.value) return;
    _pending.value = true;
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
      if (mounted) _pending.value = false;
    }
  }

  Widget _actionButton({
    required String text,
    required VoidCallback onPressed,
    EdgeInsets? margin,
  }) {
    return ValueListenableBuilder<bool>(
      valueListenable: _pending,
      builder: (context, pending, _) => Stack(
        alignment: Alignment.center,
        children: [
          NsgButton(
            margin: margin,
            disabled: pending,
            onPressed: onPressed,
            text: pending ? '' : text,
          ),
          if (pending)
            Padding(
              padding: margin ?? EdgeInsets.zero,
              child: SizedBox(
                key: const ValueKey('nsgLogin.progress'),
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: nsgtheme.colorMainText,
                ),
              ),
            ),
        ],
      ),
    );
  }

  ///Запросить код проверки в виде СМС или t-mail в зависимости от loginType
  void doSmsRequest(
    BuildContext context, {
    NsgLoginType loginType = NsgLoginType.email,
    String? password,
    required String firebaseToken,
  }) {
    if (_pending.value) return;
    if (!_formKey.currentState!.validate()) return;
    if (currentState == NsgLoginState.registration &&
        phoneRegistrationCodeBlocked(
          loginType: loginType,
          usePhoneRegistration: widget.widgetParams.usePhoneRegistration,
        )) {
      return;
    }

    NsgMetrica.reportLoginStart(loginType.toString());

    /* -------------------------------------------------------------- Если введён пароль -------------------------------------------------------------- */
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
      _runServerAction(() async {
        //Регистрация нового пользователя/восстановление пароля по e-mail или вход по паролю
        //Определяется наличием или отсутствием captchaCode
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
        // Код ушёл на [login], подтверждать его нужно с тем же адресом.
        if (currentState == NsgLoginState.verification) {
          byPhone ? phoneNumber = login : email = login;
        }
      }),
    );
  }

  void refreshCaptcha() {
    isCaptchaLoading = true;
    if (!widget.widgetParams.useCaptcha) return;
    _loadCaptureImage().then(
      (value) => setState(() {
        captureImage = value;
        _captchaController!.value = TextEditingValue.empty;
        isCaptchaLoading = false;
        if (updateTimer != null) {
          updateTimer!.cancel();
        }
        secondsLeft = 120;
        updateTimer = Timer.periodic(
          const Duration(seconds: 1),
          (Timer t) => captchaTimer(t),
        );
      }),
    );
  }

  void captchaTimer(Timer timer) {
    if (secondsLeft > 0) {
      setState(() {
        secondsLeft--;
      });
    } else {
      updateTimer!.cancel();
      updateTimer = null;
      refreshCaptcha();
    }
  }

  void gotoNextPage(BuildContext? context) async {
    //FIXME_FUTURE`: navigation
    // var result = await Navigator.push<bool>(context!,
    //     MaterialPageRoute(builder: (context) => _getVerificationWidget()));
    // //var result = await Get.to(_getVerificationWidget);
    // if (result ??= false) {
    //   setState(() {
    //     isLoginSuccessfull = true;
    //   });
    //   if (widget.widgetParams.loginSuccessful != null) {
    //     widget.widgetParams.loginSuccessful!(
    //         context, widget.widgetParams.parameter);
    //   }
    // } else {
    //   refreshCaptcha();
    // }
  }

  Widget getContextSuccessful(BuildContext context) {
    return Center(
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 15.0),
        color: widget.widgetParams.cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10.0),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15.0, vertical: 15.0),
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

  ///Элементы управления для состояния login
  List<Widget> _loginStateWidget() {
    return [
      if (widget.widgetParams.useEmailLogin &&
          widget.widgetParams.usePhoneLogin)
        Padding(
          padding: const EdgeInsets.only(bottom: 5, top: 5),
          child: Row(
            children: [
              Expanded(
                child: NsgCheckBox(
                  margin: EdgeInsets.zero,
                  key: GlobalKey(),
                  radio: true,
                  label: widget.widgetParams.textEnterEmail,
                  onPressed: (bool currentValue) {
                    if (_pending.value) return;
                    setState(() {
                      loginType = NsgLoginType.email;
                    });
                  },
                  value: loginType == NsgLoginType.email,
                ),
              ),
              Expanded(
                child: NsgCheckBox(
                  margin: EdgeInsets.zero,
                  key: GlobalKey(),
                  radio: true,
                  label: widget.widgetParams.textEnterPhone,
                  onPressed: (bool currentValue) {
                    if (_pending.value) return;
                    setState(() {
                      loginType = NsgLoginType.phone;
                    });
                  },
                  value: loginType == NsgLoginType.phone,
                ),
              ),
            ],
          ),
        ),
      if (widget.widgetParams.usePhoneLogin)
        if (loginType == NsgLoginType.phone)
          TextFormField(
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.phone,
            inputFormatters: [phoneFormatter],
            style: TextStyle(color: nsgtheme.colorText),
            textAlign: TextAlign.center,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterPhone,
            ),
            initialValue: phoneNumber,
            onChanged: (value) => phoneNumber = value,
            validator: (value) => isPhoneValid(value!)
                ? null
                : widget.widgetParams.textEnterCorrectPhone,
          ),
      if (widget.widgetParams.useEmailLogin)
        if (loginType == NsgLoginType.email)
          TextFormField(
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.emailAddress,
            inputFormatters: null,
            style: TextStyle(color: nsgtheme.colorText),
            textAlign: TextAlign.center,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterEmail,
            ),
            initialValue: email,
            onChanged: (value) => email = value,
            validator: (value) => null,
          ),
      if (widget.widgetParams.usePasswordLogin)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextFormField(
            obscureText: true,
            cursorColor: Theme.of(context).primaryColor,
            keyboardType: TextInputType.visiblePassword,
            inputFormatters: null,
            style: TextStyle(color: nsgtheme.colorText),
            textAlign: TextAlign.center,
            decoration: decor.copyWith(
              hintText: widget.widgetParams.textEnterPassword,
            ),
            onChanged: (value) {
              password = value;
            },
            validator: (value) =>
                value == null || value.isEmpty ? 'Password is required' : null,
          ),
        ),
      if (kIsWeb ||
          (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS))
        widget.loginPage.getRememberMeCheckbox()
      else
        const SizedBox(height: 10),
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
                      onPressed: () {
                        refreshCaptcha();
                      },
                      //padding: EdgeInsets.all(0.0),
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
        Container(
          decoration: const BoxDecoration(
            //color: widget.widgetParams.phoneFieldColor,
            //borderRadius: BorderRadius.circular(5.0),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 0.0,
              vertical: 10.0,
            ),
            child: TextFormField(
              cursorColor: Theme.of(context).primaryColor,
              controller: _captchaController,
              textAlign: TextAlign.center,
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
        ),
      _actionButton(
        margin: const EdgeInsets.only(top: 10),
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
        text: widget.widgetParams.headerMessageLogin.toUpperCase(),
      ),
      widget.widgetParams.usePasswordLogin &&
              widget.widgetParams.enableRegistration
          ? Padding(
              padding: const EdgeInsets.only(top: 10),
              child: InkWell(
                onTap: () {
                  if (_pending.value) return;
                  setState(() {
                    currentState = NsgLoginState.registration;
                    loginType = registrationIdentityType(
                      current: loginType,
                      usePhoneRegistration: widget.widgetParams.usePhoneRegistration,
                      useEmailLogin: widget.widgetParams.useEmailLogin,
                    );
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 10),
                  child: HoverWidget(
                    hoverChild: Text(
                      widget.widgetParams.textRegistration,
                      style: const TextStyle(),
                    ),
                    onHover: (PointerEnterEvent event) {},
                    child: Text(
                      widget.widgetParams.textRegistration,
                      style: const TextStyle(
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              ),
            )
          : const Padding(padding: EdgeInsets.only(top: 10)),
      if (widget.widgetParams.socialLoginTypes.isNotEmpty) _socialLogin(),
    ];
  }

  List<Widget> _registrationStateWidget() {
    final showPhoneRegistration = phoneRegistrationVisible(
      usePhoneLogin: widget.widgetParams.usePhoneLogin,
      usePhoneRegistration: widget.widgetParams.usePhoneRegistration,
    );
    return [
      if (showPhoneRegistration && widget.widgetParams.useEmailLogin)
        Padding(
          padding: const EdgeInsets.only(bottom: 5, top: 5),
          child: Row(
            children: [
              Expanded(
                child: NsgCheckBox(
                  margin: EdgeInsets.zero,
                  key: GlobalKey(),
                  radio: true,
                  label: widget.widgetParams.textEnterEmail,
                  onPressed: (bool currentValue) {
                    if (_pending.value) return;
                    setState(() {
                      loginType = NsgLoginType.email;
                    });
                  },
                  value: loginType == NsgLoginType.email,
                ),
              ),
              Expanded(
                child: NsgCheckBox(
                  margin: EdgeInsets.zero,
                  key: GlobalKey(),
                  radio: true,
                  label: widget.widgetParams.textEnterPhone,
                  onPressed: (bool currentValue) {
                    if (_pending.value) return;
                    setState(() {
                      loginType = NsgLoginType.phone;
                    });
                  },
                  value: loginType == NsgLoginType.phone,
                ),
              ),
            ],
          ),
        ),
      if (showPhoneRegistration)
        if (loginType == NsgLoginType.phone)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextFormField(
              cursorColor: Theme.of(context).primaryColor,
              keyboardType: TextInputType.phone,
              inputFormatters: [phoneFormatter],
              // style: widget.widgetParams.textPhoneField,
              style: TextStyle(color: nsgtheme.colorText),
              textAlign: TextAlign.center,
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
        if (loginType == NsgLoginType.email)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextFormField(
              cursorColor: Theme.of(context).primaryColor,
              keyboardType: TextInputType.emailAddress,
              inputFormatters: null,
              style: TextStyle(color: nsgtheme.colorText),
              textAlign: TextAlign.center,
              decoration: decor.copyWith(
                hintText: widget.widgetParams.textEnterEmail,
              ),
              initialValue: email,
              onChanged: (value) => email = value,
              validator: (value) => null,
            ),
          ),
      const SizedBox(height: 15),

      /// GET CODE кнопка
      _actionButton(
        margin: EdgeInsets.zero,
        onPressed: () {
          doSmsRequest(
            context,
            firebaseToken: firebaseToken,
            loginType: loginType,
          );
        },
        text: widget.widgetParams.textSendSms.toUpperCase(),
      ),
      const SizedBox(height: 15),
      if (widget.widgetParams.socialLoginTypes.isNotEmpty) _socialLogin(),
    ];
  }

  ///Виджет ввода кода верификации
  ///при использовании варианта авторизации по паролю, установка нового пароля пользователя
  List<Widget> _verificationStateWidget() {
    ValueNotifier<PasswordStrength?>? passwordListener;
    if (widget.widgetParams.passwordIndicator != null) {
      passwordListener = ValueNotifier(null);
    }
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          widget.widgetParams.headerMessageVerification,
          style: widget.widgetParams.headerMessageStyle,
          textAlign: TextAlign.center,
        ),
      ),
      if (_codeRepeatLeft != null) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            tran.code_already_sent_retry_in(
              formatCodeRepeatClock(_codeRepeatLeft!),
            ),
            textAlign: TextAlign.center,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            tran.code_already_sent_try_other_channel,
            textAlign: TextAlign.center,
          ),
        ),
      ],
      _getInput(
        hintText: widget.widgetParams.textEnterCode,
        initialValue: securityCode,
        autofillHints: nsgOneTimeCodeAutofillHints,
        keyboardType: nsgOneTimeCodeKeyboardType,
        inputFormatters: nsgOneTimeCodeInputFormatters(),
        // Код проверяется всегда, а не через «совпадает ли с повтором пароля»,
        // как остальные поля этого помощника.
        alwaysValidate: true,
        onChanged: (value) {
          securityCode = value;
          //Пользователь исправляет код — убираем прошлую ошибку
          if (_verificationError != '') {
            setState(() => _verificationError = '');
          }
        },
        validator: (value) => isNsgLoginCodeComplete(value)
            ? null
            : 'Enter confirmation code from message',
      ),
      if (_verificationError != '')
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            _verificationError,
            textAlign: TextAlign.center,
            style: TextStyle(color: nsgtheme.colorError, fontWeight: FontWeight.w500),
          ),
        ),
      if (widget.widgetParams.usePasswordLogin)
        _getInput(
          hintText: widget.widgetParams.textEnterNewPassword,
          initialValue: newPassword1,
          obscureText: true,
          autofillHints: nsgNewPasswordAutofillHints,
          onChanged: (value) {
            if (widget.widgetParams.passwordIndicator != null) {
              passwordListener!.value = widget.widgetParams.passwordIndicator!(
                value,
              );
            }
            newPassword1 = value;
          },
          validator: widget.widgetParams.passwordValidator,
        ),
      if (widget.widgetParams.usePasswordLogin)
        _getInput(
          hintText: widget.widgetParams.textEnterPasswordAgain,
          initialValue: newPassword2,
          obscureText: true,
          autofillHints: nsgNewPasswordAutofillHints,
          onChanged: (value) => newPassword2 = value,
          validator: (value) =>
              value == newPassword1 ? null : 'Passwords mistmatch',
        ),
      if (widget.widgetParams.usePasswordLogin &&
          widget.widgetParams.passwordIndicator != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 15),
          child: _getIndicator(
            listener: passwordListener!,
            colors: passwordStrengthColors,
            values: PasswordStrength.values,
            messages: passwordStrengthMessages,
            defaultColor: Colors.blueGrey,
            defaultMessage: 'Password is empty',
          ),
        ),

      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: InkWell(
          onTap: () {
            if (_pending.value) return;
            currentState = NsgLoginState.login;
            // captchaCode = '';
            setState(() {});
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 10),
            child: HoverWidget(
              hoverChild: Text(
                NsgLoginLocalizations.of(context)?.try_another_login_method ?? 'Try another login method',
                style: const TextStyle(),
              ),
              onHover: (PointerEnterEvent event) {},
              child: Text(
                NsgLoginLocalizations.of(context)?.try_another_login_method ?? 'Try another login method',
                style: const TextStyle(decoration: TextDecoration.underline),
              ),
            ),
          ),
        ),
      ),

      /// CONFIRM кнопка
      _actionButton(
        margin: EdgeInsets.zero,
        onPressed: () {
          setNewPassword(
            context,
            securityCode: securityCode,
            loginType: loginType,
            newPassword: newPassword1,
          );
        },
        text: widget.widgetParams.textConfirm.toUpperCase(),
      ),
    ];
  }

  Widget _getInput({
    String hintText = '',
    String? initialValue,
    TextInputType keyboardType = TextInputType.text,
    Iterable<String> autofillHints = const [],
    List<TextInputFormatter>? inputFormatters,
    bool alwaysValidate = false,
    bool obscureText = false,
    Function(String)? onChanged,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        autofillHints: autofillHints,
        cursorColor: Theme.of(context).primaryColor,
        keyboardType: keyboardType,
        inputFormatters: inputFormatters,
        style: TextStyle(color: nsgtheme.colorText),
        textAlign: TextAlign.center,
        decoration: decor.copyWith(hintText: hintText),
        initialValue: initialValue,
        onChanged: onChanged,
        validator: (value) {
          if (!alwaysValidate && value != newPassword2) return null;
          if (validator != null) return validator(value);
          return null;
        },
        obscureText: obscureText,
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
                  for (int i = 0; i < values.length; i++) {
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
                for (int i = 0; i < values.length; i++) {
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

  Widget _socialLogin() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: widget.widgetParams.socialLoginTypes
              .where((i) => i is! MainLoginType)
              .map((i) {
                Future<void> onSocialTap() async {
                  if (_pending.value) return;
                  nsgFutureProgressAndException(
                    func: () async {
                      try {
                        var success = await socialProvider.processLogin(
                          i,
                          context: context,
                          onAuthLink: (url) async {
                            NsgSocialLoginResponse? response;
                            if (!kIsWeb) {
                              await showNsgDialog(
                                contentPadding: EdgeInsets.zero,
                                context: context,
                                title: tran.authorization_social(i.socialName),
                                child: SizedBox(
                                  width:
                                      MediaQuery.of(context).size.width * 0.8,
                                  height:
                                      MediaQuery.of(context).size.height * 0.6,
                                  child: NsgSocialLoginWidget(
                                    authUrl: url,
                                    onVerify: (res) async {
                                      response = res;
                                    },
                                  ),
                                ),
                                buttons: [],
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
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: i.socialLoginButton(onSocialTap),
                );
              })
              .toList(),
        ),
      ),
    );
  }

  ///Установить новый пароль пользователя
  ///securityCode - код верификации, полученный на предыдущем этапе
  ///loginType - тип логина (телефон/емаил)
  ///newPassword - новый (устанавливаемый) пароль
  Future setNewPassword(
    BuildContext context, {
    required String securityCode,
    required NsgLoginType loginType,
    required String newPassword,
  }) async {
    if (_pending.value) return;
    if (!_formKey.currentState!.validate()) return;
    //Код короче 6 цифр форма пропускает (валидатор нейтрализован обёрткой в
    //_getInput), а сервер на такой запрос отвечает тем же «неверный код» —
    //отвечаем сразу и понятнее, не тратя попытку.
    if (securityCode.length < 6) {
      setState(() => _verificationError = widget.widgetParams.textEnterCode);
      return;
    }
    if (_verificationError != '') {
      setState(() => _verificationError = '');
    }
    await _runServerAction(() async {
      final answer = await widget.provider.phoneLogin(
        phoneNumber: loginType == NsgLoginType.phone ? phoneNumber : email,
        securityCode: securityCode,
        register: true,
        newPassword: newPassword,
      );
      if (!mounted || !context.mounted) return;
      checkRequestNewPasswordanswer(context, answer);
    });
  }

  ///Проверка результата попытки установить новый пароль пользователя фукцией setNewPassword
  ///answerCode - проверяемый код ответа
  void checkRequestNewPasswordanswer(
    BuildContext? context,
    NsgLoginResponse answerCode,
  ) {
    if (updateTimer != null) {
      updateTimer!.cancel();
    }
    //Код ноль - пароль установлен успешно, переходим на страницу приложения
    if (answerCode.errorCode == 0) {
      NsgMetrica.reportLoginSuccess('Phone');
      if (widget.widgetParams.eventLoginWidgweClosed != null) {
        widget.widgetParams.eventLoginWidgweClosed!(true);
      }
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
    //Если код ответа отличен от нуля - это ошибка, расшифровываем её и показываем пользователю
    //TODO_FUTURE: проверить остались ли еще попытки ввода кода подтверждения или требуется новый.
    var errorMessage = widget.widgetParams.errorMessageByStatusCode!(
      answerCode.errorCode,
    );
    //Расшифровка по коду знает не про все коды сервера (например, сервер 112
    //отдаёт 40303 «Введен неправильный код»), а на неизвестный код выдаёт
    //«Произошла ошибка N» либо пустую строку — которую showError молча
    //проглатывает. Текст сервера точнее, поэтому берём его как основной.
    if (answerCode.errorMessage.isNotEmpty) {
      errorMessage = answerCode.errorMessage;
    }
    //Показ ошибки — до отправки метрики: если та бросит исключение,
    //пользователь всё равно увидит причину (иначе экран молчит).
    if (mounted) {
      setState(() => _verificationError = errorMessage);
    }
    widget.widgetParams.showError(context, errorMessage);
    NsgMetrica.reportLoginFailed('Phone', answerCode.toString());
  }
}
