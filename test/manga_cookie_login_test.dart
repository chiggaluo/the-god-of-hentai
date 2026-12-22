import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/manga/eh_client.dart';

void main() {
  group('EhClient.parseCookieMap', () {
    test('解析普通 Cookie 请求头并忽略属性', () {
      final map = EhClient.instance.parseCookieMap(
        'ipb_member_id=12345; ipb_pass_hash=abc123; igneous=xyz; '
        'path=/; expires=Wed, 21 Oct 2026 07:28:00 GMT',
      );
      expect(map['ipb_member_id'], '12345');
      expect(map['ipb_pass_hash'], 'abc123');
      expect(map['igneous'], 'xyz');
      expect(map.containsKey('path'), isFalse);
      expect(map.containsKey('expires'), isFalse);
    });

    test('解析带 Cookie: 前缀的多行文本和引号值', () {
      final map = EhClient.instance.parseCookieMap(
        'Cookie: ipb_member_id=42;\n'
        'ipb_pass_hash="deadbeef"; sk="a=b"; HttpOnly',
      );
      expect(map['ipb_member_id'], '42');
      expect(map['ipb_pass_hash'], 'deadbeef');
      expect(map['sk'], 'a=b');
      expect(map.containsKey('HttpOnly'), isFalse);
    });

    test('解析 Cookie-Editor 导出的 JSON 数组', () {
      final map = EhClient.instance.parseCookieMap(
        '[{"name":"ipb_member_id","value":"7"},'
        '{"name":"ipb_pass_hash","value":"hash"},'
        '{"name":"igneous","value":"ign"}]',
      );
      expect(map['ipb_member_id'], '7');
      expect(map['ipb_pass_hash'], 'hash');
      expect(map['igneous'], 'ign');
    });
  });
}
