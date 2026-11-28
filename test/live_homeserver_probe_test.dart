// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// 真实服务器探针（需要网络，故意不进 CI 的 quality job）：
//
// 用登录页真正调用的那条链 —— normalizeHomeserverUri() + Client.checkHomeserver()
// —— 对着 matrix.toolokai.com:23456 打一次，验证两件事：
//
// 1. 裸地址不规范化时，拼出来的探测 URL 就是用户看到的
//    `matrix.toolokai.com:_matrix/client/versions`（host 为空），探测必然失败；
// 2. 规范化之后探测成功，返回的登录流程里有 m.login.password（也就是登录页
//    会继续走到账号密码表单，而不是停在错误提示上）。
//
// 手动跑：flutter test test/live_homeserver_probe_test.dart
//
// 注意：这里**不**调用 TestWidgetsFlutterBinding.ensureInitialized()，
// 那个 binding 会把所有 HTTP 请求挡掉并返回 400，真实探针就没意义了。

import 'package:fluffychat/utils/sign_in_flows/check_homeserver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

const _bareAddress = 'matrix.toolokai.com:23456';

/// checkHomeserver 只用 API 方法，不碰数据库；给 Client 一个什么都不做的
/// 数据库占位，免得为了一个网络探针去初始化 sqlcipher。
class _NoopDatabase implements DatabaseApi {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Client _client(String name) =>
    Client(name, database: _NoopDatabase(), logLevel: Level.warning);

void main() {
  test('裸地址不规范化时，探测 URL 的 host 是空的（bug 现场）', () async {
    final broken = Uri.parse(_bareAddress);
    expect(broken.scheme, 'matrix.toolokai.com');
    expect(broken.host, isEmpty);

    final probe = broken.resolve('/_matrix/client/versions');
    expect(probe.host, isEmpty);
    // 用户报错里的那一串：`No host specified in URI
    // matrix.toolokai.com:_matrix/client/versions`（不同 SDK 版本拼出来的
    // 斜杠数量略有差别，关键是 scheme 被吃掉、host 为空）。
    expect(probe.toString(), startsWith('matrix.toolokai.com:'));
    expect(probe.toString(), endsWith('_matrix/client/versions'));

    // 拿这个 URI 去探测一定是失败（不同平台报错文案不同：
    // dart:io 上是 `No host specified in URI ...`）。
    await expectLater(
      _client(
        'fluffychat-login-probe-broken',
      ).checkHomeserver(broken).timeout(const Duration(seconds: 10)),
      throwsA(anything),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('规范化后同样的裸地址能探测成功，并给出 m.login.password', () async {
    final client = _client('fluffychat-login-probe-fixed');
    final homeserver = normalizeHomeserverUri(_bareAddress);
    expect(homeserver.host, 'matrix.toolokai.com');
    expect(homeserver.port, 23456);

    final (wellKnown, versions, loginFlows, _) = await client
        .checkHomeserver(homeserver, fetchAuthMetadata: true)
        .timeout(const Duration(seconds: 20));

    final flows = loginFlows.map((flow) => flow.type).toList();
    // ignore: avoid_print
    print(
      'probe ok: base=${client.homeserver} '
      'wellKnown=${wellKnown?.mHomeserver.baseUrl} '
      'versions=${versions.versions.length} flows=$flows',
    );

    expect(client.homeserver, isNotNull);
    expect(client.homeserver!.host, 'matrix.toolokai.com');
    expect(client.homeserver!.port, 23456);
    expect(flows, contains('m.login.password'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
