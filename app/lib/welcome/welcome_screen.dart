import 'package:flutter/material.dart';

import '../home/pixel_icons.dart';
import '../theme/cb_theme.dart';
import '../widgets/cb_widgets.dart';
import 'welcome.dart';
import 'welcome_art.dart';

/// The welcome: what ClipBridge is, what it does, what the agent is for,
/// where your data lives and goes, then where to start. Calls [onDone] with
/// the choice (or [WelcomeAction.home] when skipped).
class WelcomeScreen extends StatefulWidget {
  final void Function(WelcomeAction action) onDone;
  const WelcomeScreen({super.key, required this.onDone});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _pages = PageController();
  int _page = 0;

  static const _count = 6;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) {
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final last = _page == _count - 1;
    return Scaffold(
      body: CellBackground(
        child: SafeArea(
          child: Column(
            children: [
              Container(
                height: 52,
                padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: _Dots(count: _count, page: _page),
                    ),
                    if (!last)
                      TextButton(
                        onPressed: () => widget.onDone(WelcomeAction.home),
                        style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
                        child: const Text('SKIP'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: PageView(
                  controller: _pages,
                  onPageChanged: (i) => setState(() => _page = i),
                  children: [
                    const _HelloPage(),
                    const _HowPage(),
                    const _AppsPage(),
                    const _AgentPage(),
                    const _DataPage(),
                    _StartPage(onDone: widget.onDone),
                  ],
                ),
              ),
              if (!last)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Row(
                    children: [
                      if (_page > 0)
                        OutlinedButton(
                          onPressed: () => _go(_page - 1),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(96, 48)),
                          child: const Text('BACK'),
                        ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () => _go(_page + 1),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(120, 48),
                          foregroundColor: scheme.onPrimary,
                        ),
                        child: Text(_page == 0 ? 'SHOW ME' : 'NEXT'),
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
}

/// Which page you're on, as pixel squares.
class _Dots extends StatelessWidget {
  final int count;
  final int page;
  const _Dots({required this.count, required this.page});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Page ${page + 1} of $count',
      child: Row(
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              margin: const EdgeInsets.only(right: 6),
              width: i == page ? 22 : 8,
              height: 8,
              color: i == page ? scheme.primary : scheme.outlineVariant,
            ),
        ],
      ),
    );
  }
}

/// A page's layout: art, a heading, then its body, scrolling if it must.
class _Page extends StatelessWidget {
  final Widget? art;
  final String heading;
  final String? lead;
  final List<Widget> children;

  const _Page({this.art, required this.heading, this.lead, this.children = const []});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (art case final a?) ...[Center(child: a), const SizedBox(height: 28)],
          Semantics(
            header: true,
            child: Text(heading, style: CbType.heading(context, 20, scheme.onSurface)),
          ),
          if (lead case final l?) ...[
            const SizedBox(height: 10),
            Text(l, style: CbType.mono(13, scheme.onSurfaceVariant).copyWith(height: 1.45)),
          ],
          const SizedBox(height: 18),
          ...children,
        ],
      ),
    );
  }
}

/// An icon, a title and a sentence or two.
class _Row extends StatelessWidget {
  final Widget icon;
  final String title;
  final String text;
  const _Row({required this.icon, required this.title, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 30, child: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: CbType.mono(13, scheme.onSurface, weight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(text, style: CbType.mono(12, scheme.onSurfaceVariant).copyWith(height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HelloPage extends StatelessWidget {
  const _HelloPage();

  @override
  Widget build(BuildContext context) => const _Page(
    art: Padding(padding: EdgeInsets.only(top: 24), child: LogoReveal()),
    heading: 'WELCOME TO CLIPBRIDGE',
    lead:
        'Your phone becomes your computer\'s clipboard, keyboard and mouse, through a small '
        'USB dongle. Copy on your phone and paste on your computer, type and point from the '
        'couch, and run your own one-tap shortcuts.\n\n'
        'It works with any computer that takes a USB keyboard: no account, no cloud.',
  );
}

class _HowPage extends StatelessWidget {
  const _HowPage();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Page(
      art: const SizedBox(width: 300, child: FlowArt()),
      heading: 'HOW IT WORKS',
      children: [
        StaggerIn(
          children: [
            _Row(
              icon: Glyph(Glyph.phone, size: 26, color: scheme.primary),
              title: 'Your phone',
              text: 'Where you copy, type, tap shortcuts and use the trackpad.',
            ),
            _Row(
              icon: PixelIcon('dongle', size: 26, color: scheme.secondary),
              title: 'The dongle',
              text:
                  'Plugged into your computer. It talks to your phone over Bluetooth, encrypted '
                  'with a key only the two of them have, and to the computer as a USB keyboard and '
                  'mouse.',
            ),
            _Row(
              icon: Glyph(Glyph.computer, size: 26, color: scheme.tertiary),
              title: 'Your computer',
              text: 'Sees an ordinary keyboard and mouse, so it needs nothing installed to work.',
            ),
          ],
        ),
      ],
    );
  }
}

class _AppsPage extends StatelessWidget {
  const _AppsPage();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget icon(String name, [Color? c]) => PixelIcon(name, size: 26, color: c ?? scheme.primary);
    return _Page(
      heading: 'WHAT YOU CAN DO',
      lead: 'Everything is an app on your home screen. Hold the home screen to arrange it.',
      children: [
        StaggerIn(
          children: [
            _Row(
              icon: icon('clipboard'),
              title: 'Clipboard',
              text: 'Send what you copied to the computer, or get the computer\'s clipboard back.',
            ),
            _Row(
              icon: icon('mouse'),
              title: 'Keys & Mouse',
              text: 'A trackpad, mouse buttons and a live keyboard, also as home screen widgets.',
            ),
            _Row(
              icon: icon('history'),
              title: 'History and Library',
              text: 'Everything you send, plus saved text, shortcuts and multi-step macros.',
            ),
            _Row(
              icon: icon('store', scheme.tertiary),
              title: 'Store',
              text:
                  'Extensions: presenter remotes, shortcut decks, dev tools and more. Each shows what '
                  'it can do before you install it.',
            ),
            _Row(
              icon: icon('chat'),
              title: 'Chat',
              text:
                  'Describe a tool and an AI builds it as an extension, with your own Claude or '
                  'OpenRouter key.',
            ),
          ],
        ),
      ],
    );
  }
}

class _AgentPage extends StatelessWidget {
  const _AgentPage();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Page(
      art: const SizedBox(width: 320, child: AgentArt()),
      heading: 'THE AGENT (OPTIONAL)',
      lead:
          'On its own, the dongle types what you send, like a fast typist: plain text, up to '
          '8 KB, on a US keyboard layout.',
      children: [
        StaggerIn(
          children: [
            _Row(
              icon: PixelIcon('clipboard', size: 26, color: scheme.primary),
              title: 'With the agent',
              text:
                  'A small program on your computer puts what you send straight onto its clipboard: '
                  'instant, nothing typed into the window in front, any language, long text and '
                  'images. It also lets your phone fetch the computer\'s clipboard.',
            ),
            _Row(
              icon: Icon(Icons.download_outlined, color: scheme.secondary),
              title: 'Installing it',
              text:
                  'Open Computer Setup and tap Install: the dongle types the installer into a '
                  'terminal for you. It downloads from GitHub, is checked against its checksum, runs '
                  'as your user (no administrator rights) and starts at login. macOS, Windows and '
                  'Linux.',
            ),
          ],
        ),
      ],
    );
  }
}

class _DataPage extends StatelessWidget {
  const _DataPage();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget icon(IconData i, [Color? c]) => Icon(i, color: c ?? scheme.primary);
    return _Page(
      art: Glyph(Glyph.lock, size: 56, color: scheme.primary),
      heading: 'YOUR DATA',
      lead: 'There\'s no ClipBridge server and no account. Here\'s exactly where things go.',
      children: [
        StaggerIn(
          children: [
            _Row(
              icon: icon(Icons.phone_iphone),
              title: 'On this phone',
              text:
                  'History, Library, layouts and chats are in an encrypted database. Its key, your '
                  'dongle pairings and any AI keys are in the iOS Keychain, kept on this device. '
                  'Settings and extensions\' saved values are in the app\'s ordinary storage.',
            ),
            _Row(
              icon: icon(Icons.bluetooth),
              title: 'Phone to dongle',
              text:
                  'Encrypted (AES-256-GCM) with a key made when you pair, which you confirm with a '
                  'code typed on your computer and the dongle\'s button. The dongle keeps the key, '
                  'not what you send.',
            ),
            _Row(
              icon: icon(Icons.usb),
              title: 'Dongle to computer',
              text:
                  'Over the USB cable, as keystrokes, or to the agent. Like a keyboard, the cable '
                  'carries plain text. The agent only sends anything back when your phone asks.',
            ),
            _Row(
              icon: icon(Icons.public, scheme.tertiary),
              title: 'The internet',
              text:
                  'Only the Store list (signed, from GitHub), firmware updates (from GitHub) and, '
                  'when you use Chat, your messages to the AI service you chose. No analytics.',
            ),
          ],
        ),
      ],
    );
  }
}

class _StartPage extends StatelessWidget {
  final void Function(WelcomeAction) onDone;
  const _StartPage({required this.onDone});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget option(
      WelcomeAction a,
      Widget icon,
      String title,
      String text, {
      bool primary = false,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: primary ? scheme.primaryContainer : CbColors.card(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: primary ? scheme.primary : scheme.outlineVariant),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onDone(a),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                SizedBox(width: 30, child: icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: CbType.heading(
                          context,
                          14,
                          primary ? scheme.onPrimaryContainer : scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        text,
                        style: CbType.mono(
                          12,
                          primary ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
    return _Page(
      heading: 'WHERE TO START',
      lead: 'You can see this again any time from Settings.',
      children: [
        StaggerIn(
          children: [
            option(
              WelcomeAction.pair,
              PixelIcon('dongle', size: 26, color: scheme.onPrimaryContainer),
              'PAIR A DONGLE',
              'Plug it into your computer, then pair once.',
              primary: true,
            ),
            option(
              WelcomeAction.agent,
              Icon(Icons.download_outlined, color: scheme.secondary),
              'SET UP THE AGENT',
              'Open Computer Setup (after pairing).',
            ),
            option(
              WelcomeAction.chat,
              PixelIcon('chat', size: 26, color: scheme.primary),
              'TRY CHAT',
              'Build a tool by describing it.',
            ),
            option(
              WelcomeAction.home,
              Icon(Icons.home_outlined, color: scheme.onSurfaceVariant),
              'JUST GO HOME',
              'Look around first.',
            ),
          ],
        ),
      ],
    );
  }
}
