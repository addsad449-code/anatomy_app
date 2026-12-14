import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'content.dart';
import 'model3d.dart';

// Лучшие результаты тестов в процентах. Сохраняются на устройстве.
final progress = ValueNotifier<Map<String, int>>({});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('progress');
    if (saved != null) {
      progress.value = Map<String, int>.from(jsonDecode(saved) as Map);
    }
    progress.addListener(
        () => prefs.setString('progress', jsonEncode(progress.value)));
  } catch (e) {
    debugPrint('Прогресс недоступен: $e');
  }
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Анатомия Pro',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const MainScreen(),
    );
  }
}

// ================= ГЛАВНЫЙ ЭКРАН =================

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _index = 0;

  static const _sections = [
    (Icons.menu_book, 'Предметы'),
    (Icons.view_in_ar, '3D Атлас'),
    (Icons.quiz, 'Тесты'),
    (Icons.insights, 'Прогресс'),
  ];

  @override
  Widget build(BuildContext context) {
    // На Windows и планшете меню слева, на iPhone — снизу.
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final body = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: IndexedStack(
          index: _index,
          children: const [SubjectsTab(), AtlasTab(), TestsTab(), ProgressTab()],
        ),
      ),
    );
    void select(int i) => setState(() => _index = i);

    return Scaffold(
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _index,
                  onDestinationSelected: select,
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final (icon, label) in _sections)
                      NavigationRailDestination(
                          icon: Icon(icon), label: Text(label)),
                  ],
                ),
                Expanded(child: body),
              ],
            )
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: select,
              destinations: [
                for (final (icon, label) in _sections)
                  NavigationDestination(icon: Icon(icon), label: label),
              ],
            ),
    );
  }
}

void open(BuildContext context, Widget screen) {
  Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
}

// ================= ПРЕДМЕТЫ И ПОИСК =================

class SubjectsTab extends StatefulWidget {
  const SubjectsTab({super.key});

  @override
  State<SubjectsTab> createState() => _SubjectsTabState();
}

class _SubjectsTabState extends State<SubjectsTab> {
  String _query = '';

  bool _matches(Topic t) {
    final text = [
      t.title,
      t.subject,
      ...t.notes,
      ...t.parts.values.map((p) => '${p.name} ${p.notes}'),
    ].join(' ').toLowerCase();
    return text.contains(_query.trim().toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    final found = topics.where(_matches).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Предметы')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Поиск по темам и конспектам',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 12),
          if (found.isEmpty) const Text('Ничего не найдено'),
          for (final subject in subjects.entries)
            if (found.any((t) => t.subject == subject.key)) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(subject.key, style: Theme.of(context).textTheme.titleLarge),
              ),
              for (final topic in found.where((t) => t.subject == subject.key))
                Card(
                  child: ListTile(
                    leading: Icon(subject.value),
                    title: Text(topic.title),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => open(context, TopicScreen(topic: topic)),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}

// ================= ЭКРАН ТЕМЫ =================

class TopicScreen extends StatelessWidget {
  final Topic topic;
  const TopicScreen({super.key, required this.topic});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(topic.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final note in topic.notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('• $note', style: const TextStyle(fontSize: 17, height: 1.4)),
            ),
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: ListTile(
              leading: const Icon(Icons.lightbulb),
              title: const Text('Интересный факт'),
              subtitle: Text(topic.fact),
            ),
          ),
          const SizedBox(height: 16),
          if (topic.atlasKey != null)
            FilledButton.icon(
              onPressed: () => open(context, ModelScreen(topic: topic)),
              icon: const Icon(Icons.view_in_ar),
              label: const Text('Открыть 3D-модель'),
            ),
          FilledButton.tonalIcon(
            onPressed: () => open(context,
                QuizScreen(title: '${topic.title}: тест', questions: topic.quiz)),
            icon: const Icon(Icons.quiz),
            label: const Text('Пройти тест'),
          ),
          OutlinedButton.icon(
            onPressed: () => open(context,
                QuizScreen(title: '${topic.title}: задачи', questions: topic.cases)),
            icon: const Icon(Icons.medical_services),
            label: const Text('Клинические задачи'),
          ),
        ],
      ),
    );
  }
}

// ================= 3D АТЛАС =================

class AtlasTab extends StatelessWidget {
  const AtlasTab({super.key});

  @override
  Widget build(BuildContext context) {
    final models = topics.where((t) => t.atlasKey != null).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('3D Атлас')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final topic in models)
            Card(
              child: ListTile(
                leading: const Icon(Icons.view_in_ar),
                title: Text(topic.title),
                subtitle: Text('Частей: ${topic.parts.length}'),
                onTap: () => open(context, ModelScreen(topic: topic)),
              ),
            ),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              '3D-модели: BodyParts3D, © The Database Center for Life Science, '
              'лицензия CC BY 4.0. Модели изменены.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

// ================= ТЕСТЫ =================

class TestsTab extends StatelessWidget {
  const TestsTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Тесты')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.shuffle),
              title: const Text('Экзамен по всем темам'),
              subtitle: const Text('Вопросы в случайном порядке'),
              onTap: () {
                final all = [for (final t in topics) ...t.quiz]..shuffle();
                open(context, QuizScreen(title: 'Экзамен', questions: all));
              },
            ),
          ),
          for (final topic in topics)
            Card(
              child: ListTile(
                title: Text(topic.title),
                subtitle: Text(topic.subject),
                onTap: () => open(context,
                    QuizScreen(title: '${topic.title}: тест', questions: topic.quiz)),
              ),
            ),
        ],
      ),
    );
  }
}

class QuizScreen extends StatefulWidget {
  final String title;
  final List<Question> questions;
  const QuizScreen({super.key, required this.title, required this.questions});

  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  int _index = 0;
  int _score = 0;
  int? _selected;
  bool _finished = false;

  void _answer(int i) {
    if (_selected != null) return;
    setState(() {
      _selected = i;
      if (i == widget.questions[_index].correct) _score++;
    });
  }

  void _next() {
    if (_index < widget.questions.length - 1) {
      setState(() {
        _index++;
        _selected = null;
      });
      return;
    }
    final percent = (_score * 100 / widget.questions.length).round();
    final best = progress.value[widget.title] ?? 0;
    progress.value = {
      ...progress.value,
      widget.title: percent > best ? percent : best,
    };
    setState(() => _finished = true);
  }

  void _restart() {
    setState(() {
      _index = 0;
      _score = 0;
      _selected = null;
      _finished = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: _finished ? _buildResult() : _buildQuestion(),
    );
  }

  Widget _buildResult() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$_score из ${widget.questions.length}',
              style: Theme.of(context).textTheme.displayMedium),
          const SizedBox(height: 16),
          FilledButton(onPressed: _restart, child: const Text('Пройти заново')),
        ],
      ),
    );
  }

  Widget _buildQuestion() {
    final q = widget.questions[_index];
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        LinearProgressIndicator(value: (_index + 1) / widget.questions.length),
        const SizedBox(height: 16),
        Text(q.text, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        for (var i = 0; i < q.options.length; i++)
          Card(
            color: _selected == null
                ? null
                : i == q.correct
                    ? colors.primaryContainer
                    : i == _selected
                        ? colors.errorContainer
                        : null,
            child: ListTile(
              title: Text(q.options[i]),
              trailing: _selected == null
                  ? null
                  : i == q.correct
                      ? const Icon(Icons.check)
                      : i == _selected
                          ? const Icon(Icons.close)
                          : null,
              onTap: () => _answer(i),
            ),
          ),
        if (_selected != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(q.explanation),
          ),
          FilledButton(
            onPressed: _next,
            child: Text(_index < widget.questions.length - 1 ? 'Дальше' : 'Результат'),
          ),
        ],
      ],
    );
  }
}

// ================= ПРОГРЕСС =================

class ProgressTab extends StatelessWidget {
  const ProgressTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Мой прогресс'),
        actions: [
          IconButton(
            tooltip: 'Сбросить прогресс',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => progress.value = {},
          ),
        ],
      ),
      body: ValueListenableBuilder<Map<String, int>>(
        valueListenable: progress,
        builder: (context, results, _) {
          if (results.isEmpty) {
            return const Center(child: Text('Пройдите первый тест'));
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final entry in results.entries)
                ListTile(
                  title: Text(entry.key),
                  subtitle: LinearProgressIndicator(value: entry.value / 100),
                  trailing: Text('${entry.value}%'),
                ),
            ],
          );
        },
      ),
    );
  }
}
