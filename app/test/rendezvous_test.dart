import 'dart:convert';

import 'package:dshchat/bridge/hosts.dart';
import 'package:dshchat/bridge/rendezvous.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 桥端 `src/host/rendezvous/crypto.ts` 生成的固定密文（node crypto：
/// HKDF-SHA256(salt=dsh-rendezvous-v1, info=room-key) → AES-256-GCM，
/// AAD=dsh-rendezvous-v1|7）。Dart 侧必须逐字节解出同一份载荷——
/// 这是跨语言契约唯一的机检点，改任一侧参数都会让这条测试红。
const _envelope = {
  'v': 1,
  'seq': 7,
  'blob': {
    'iv': 'pVvcpyVvcewlQcmk',
    'ct': 'K1qRoHZ9fMkpkZw3imm_4_07ZPhdux-47Y1b2ISBZtkblTniqMrahV7ozKL9SvNNPkZpyonpBVAA-FR6BfRn9R5aa3bWpXxcZHea99lNgMRnbCMC_-we_2i24w-szwYoh_M8f5hUEikpqWbmuOVIxS5pgO8bvWCFvgw6tP_oKT-8TJxjouqo3TQBdLbVWp-oOB1ZWTCdXNmFULVtXPEjMHgL4yF1GLb9DuNbU3SDM04DIyD7nGQ4b4Lxk1lUXkZyiv6W6geSSMU',
  },
};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RendezvousStore.config = null;
    RendezvousStore.lastSeq = 0;
    RendezvousStore.lastAddresses = const [];
  });

  test('二维码 JSON 往返，坏数据一律拒绝', () {
    const raw =
        '{"v":1,"repo":"westanke/dsh-rendezvous","branch":"master",'
        '"path":"rooms/abc.json","key":"bagz8oHHXyaiTSa1cw2VlQ"}';
    final config = RendezvousConfig.tryParse(raw);
    expect(config, isNotNull);
    expect(
      config!.rawUrl,
      'https://gitee.com/westanke/dsh-rendezvous/raw/master/rooms/abc.json',
    );
    expect(
      RendezvousConfig.tryParse(jsonEncode(config.toJson()))!.roomKey,
      config.roomKey,
    );
    expect(RendezvousConfig.tryParse('DSH1:abc'), isNull);
    expect(RendezvousConfig.tryParse('http://x#abcd'), isNull);
    expect(
      RendezvousConfig.tryParse(
        '{"v":1,"repo":"o/n","branch":"m","path":"p","key":"short"}',
      ),
      isNull,
    );
    expect(
      RendezvousConfig.tryParse(
        '{"v":1,"repo":"no-slash","branch":"m","path":"p",'
        '"key":"bagz8oHHXyaiTSa1cw2VlQ"}',
      ),
      isNull,
    );
  });

  test('解密桥端生成的密文（跨语言契约）', () async {
    const config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
    );
    final snapshot = await decryptEnvelope(config, _envelope);
    expect(snapshot.seq, 7);
    expect(snapshot.addresses, [
      'https://abc.trycloudflare.com',
      'http://192.168.1.10:3090',
    ]);
    expect(RendezvousStore.lastSeq, 7);
    expect(RendezvousStore.lastAddresses.length, 2);
  });

  test('换密钥或改密文一个字节都解不开', () async {
    const config = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'bagz8oHHXyaiTSa1cw2VlQ',
    );
    final ct = (_envelope['blob'] as Map)['ct'] as String;
    final tampered = StringBuffer();
    tampered.write(ct[0] == 'A' ? 'B' : 'A');
    tampered.write(ct.substring(1));
    final bad = {
      'v': 1,
      'seq': 7,
      'blob': {
        'iv': (_envelope['blob'] as Map)['iv'],
        'ct': tampered.toString(),
      },
    };
    expect(
      () => decryptEnvelope(config, bad),
      throwsA(isA<RendezvousException>()),
    );
    const wrongKey = RendezvousConfig(
      repo: 'westanke/dsh-rendezvous',
      branch: 'master',
      path: 'rooms/abc.json',
      roomKey: 'DHnnXQaXSgMaICHSn-DLRw',
    );
    expect(
      () => decryptEnvelope(wrongKey, _envelope),
      throwsA(isA<RendezvousException>()),
    );
  });

  test('没有会合配置时 applyRendezvous 原样返回', () async {
    const host = DshHost(
      id: 'h1',
      displayName: 'DSH Bridge',
      baseUrl: 'http://192.168.1.10:3090',
      token: 't',
      lastUsedAt: 0,
      endpoints: ['http://192.168.1.10:3090'],
    );
    final same = await applyRendezvous(host);
    expect(same.baseUrl, host.baseUrl);
    expect(same.endpoints, host.endpoints);
  });
}
