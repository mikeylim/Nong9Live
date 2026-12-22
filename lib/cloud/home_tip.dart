/// What an iPhone needs to hear before joining on the website: its home screen icon keeps its own login, so whoever
/// joins in Safari first has to join again from the icon. web/index.html works out which one applies.
enum HomeTip {
  /// In Safari (or another real browser): add the icon first, then join from it.
  addToHome,

  /// Inside a chat app, which can't add icons: open the page in Safari first.
  openInSafari;

  static HomeTip? parse(String? s) => values.asNameMap()[s];
}
