class TripleResult {
  const TripleResult({
    required this.like,
    required this.coin,
    required this.fav,
    this.coins,
    this.message,
    this.voucher,
  });

  final bool like, coin, fav;
  final int? coins;
  final String? message, voucher;

  factory TripleResult.fromUgc(Map<String, dynamic> data) => TripleResult(
    like: data['like'] == true,
    coin: data['coin'] == true,
    fav: data['fav'] == true,
    coins: data['multiply'] is int ? data['multiply'] : null,
    message: data['toast'] is String ? data['toast'] : null,
    voucher: data['v_voucher'] is String ? data['v_voucher'] : null,
  );

  factory TripleResult.fromPgc(Map<String, dynamic> data) => TripleResult(
    like: data['like'] == true || data['like'] == 1,
    coin: data['coin'] == true || data['coin'] == 1,
    fav: data['favorite'] == true || data['favorite'] == 1,
    coins: data['coin_number'] is int ? data['coin_number'] : null,
  );

  String get feedback {
    if (message?.trim().isNotEmpty == true) return message!;
    if (like && coin && fav) return '三连成功';
    final missing = [if (!like) '点赞', if (!coin) '投币', if (!fav) '收藏'];
    return '${missing.join('、')}未完成';
  }
}
