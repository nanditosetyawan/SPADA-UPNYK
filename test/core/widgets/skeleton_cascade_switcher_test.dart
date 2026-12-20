import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/core/widgets/skeleton_cascade_switcher.dart';

void main() {
  Widget wrapApp(
    Widget child, {
    bool disableAnimations = false,
  }) {
    return MaterialApp(
      theme: AppTheme.light(),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: inner!,
      ),
      home: Scaffold(body: child),
    );
  }

  group('SkeletonCascadeSwitcher & StaggerCascadeItem', () {
    testWidgets(
      'data dari cache (isLoading: false di frame 1) langsung tampil penuh tanpa jeda animasi',
      (tester) async {
        await tester.pumpWidget(
          wrapApp(
            SkeletonCascadeSwitcher(
              isLoading: false,
              skeleton: const Text('SKELETON', key: ValueKey('sk')),
              child: Column(
                children: const [
                  StaggerCascadeItem(
                    index: 0,
                    child: Text('Item 0', key: ValueKey('i0')),
                  ),
                  StaggerCascadeItem(
                    index: 1,
                    child: Text('Item 1', key: ValueKey('i1')),
                  ),
                ],
              ),
            ),
          ),
        );

        expect(find.byKey(const ValueKey('sk')), findsNothing);
        expect(find.byKey(const ValueKey('i0')), findsOneWidget);
        expect(find.byKey(const ValueKey('i1')), findsOneWidget);

        final op0 = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('i0')),
                matching: find.byType(Opacity),
              )
              .first,
        );
        final op1 = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('i1')),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(op0.opacity, 1.0);
        expect(op1.opacity, 1.0);
      },
    );

    testWidgets(
      'transisi isLoading true -> false memudarkan skeleton, menjalankan stagger berurutan item 0..5, dan langsung merender item >= 6',
      (tester) async {
        var loading = true;
        late StateSetter setHostState;

        await tester.pumpWidget(
          wrapApp(
            StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return SkeletonCascadeSwitcher(
                  isLoading: loading,
                  skeleton: const SizedBox(
                    key: ValueKey('sk_box'),
                    height: 120,
                    child: Text('Loading Skeleton'),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < 8; i++)
                        StaggerCascadeItem(
                          index: i,
                          child: SizedBox(
                            key: ValueKey('row_$i'),
                            height: 24,
                            child: Text('Row $i'),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );

        expect(find.byKey(const ValueKey('sk_box')), findsOneWidget);
        expect(find.byKey(const ValueKey('row_0')), findsNothing);

        setHostState(() => loading = false);
        await tester.pump();

        // Pada t = 140ms: item awal sudah lebih maju progres opacity-nya dibanding item belakang,
        // sedangkan item >= 6 (di luar maxStaggerItems=6) tidak dibungkus Opacity StaggerCascadeItem.
        await tester.pump(const Duration(milliseconds: 140));
        expect(find.byKey(const ValueKey('row_0')), findsOneWidget);
        expect(find.byKey(const ValueKey('row_6')), findsOneWidget);

        double itemOpacity(int idx) {
          final opFinder = find.ancestor(
            of: find.byKey(ValueKey('row_$idx')),
            matching: find.byType(Opacity),
          );
          if (opFinder.evaluate().isEmpty) return 1.0;
          return tester.widget<Opacity>(opFinder.first).opacity;
        }

        final op0 = itemOpacity(0);
        final op4 = itemOpacity(4);
        final op6 = itemOpacity(6);
        expect(op0, greaterThan(op4));
        expect(op6, 1.0);

        // Selesaikan gelombang (< 600ms) + fade out skeleton (200ms)
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sk_box')), findsNothing);
        for (var i = 0; i < 8; i++) {
          expect(find.byKey(ValueKey('row_$i')), findsOneWidget);
          expect(itemOpacity(i), 1.0);
        }
      },
    );

    testWidgets(
      'menggulir ListView setelah gelombang selesai TIDAK memutar ulang animasi stagger',
      (tester) async {
        var loading = true;
        late StateSetter setHostState;

        await tester.pumpWidget(
          wrapApp(
            StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return SizedBox(
                  height: 300,
                  child: SkeletonCascadeSwitcher(
                    isLoading: loading,
                    skeleton: const Text('SK', key: ValueKey('sk_list')),
                    child: ListView.builder(
                      itemCount: 30,
                      itemBuilder: (context, index) => StaggerCascadeItem(
                        index: index,
                        child: SizedBox(
                          key: ValueKey('list_item_$index'),
                          height: 60,
                          child: Text('Item #$index'),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );

        setHostState(() => loading = false);
        await tester.pumpAndSettle();

        // Gulir ke bawah lalu kembali ke atas
        await tester.drag(find.byType(ListView), const Offset(0, -800));
        await tester.pump();
        await tester.drag(find.byType(ListView), const Offset(0, 800));
        await tester.pump();

        expect(find.byKey(const ValueKey('list_item_0')), findsOneWidget);
        final op0 = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('list_item_0')),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(op0.opacity, 1.0);
      },
    );

    testWidgets(
      'pull-to-refresh saat data sudah ada tidak menghapus konten menjadi skeleton',
      (tester) async {
        var isRefreshing = false;
        var label = 'Versi 1';
        late StateSetter setHostState;

        await tester.pumpWidget(
          wrapApp(
            StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                const hasData = true;
                return SkeletonCascadeSwitcher(
                  // Pola standar layar SPADA: only show skeleton when no data yet
                  isLoading: isRefreshing && !hasData,
                  skeleton: const Text('SK_REFRESH', key: ValueKey('sk_ref')),
                  child: StaggerCascadeItem(
                    index: 0,
                    child: Text(label, key: const ValueKey('content_ref')),
                  ),
                );
              },
            ),
          ),
        );

        setHostState(() {
          isRefreshing = true;
        });
        await tester.pump();
        expect(find.byKey(const ValueKey('sk_ref')), findsNothing);
        expect(find.text('Versi 1'), findsOneWidget);

        setHostState(() {
          isRefreshing = false;
          label = 'Versi 2';
        });
        await tester.pump();
        expect(find.text('Versi 2'), findsOneWidget);
      },
    );

    testWidgets(
      'empty state dan error state tetap tampil penuh setelah skeleton selesai',
      (tester) async {
        var loading = true;
        var showError = false;
        late StateSetter setHostState;

        await tester.pumpWidget(
          wrapApp(
            StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return SkeletonCascadeSwitcher(
                  isLoading: loading,
                  skeleton: const Text('SK_STATE', key: ValueKey('sk_state')),
                  child: StaggerCascadeItem(
                    index: 0,
                    child: Text(
                      showError ? 'Gagal memuat' : 'Belum ada data',
                      key: const ValueKey('state_box'),
                    ),
                  ),
                );
              },
            ),
          ),
        );

        setHostState(() {
          loading = false;
          showError = true;
        });
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sk_state')), findsNothing);
        expect(find.text('Gagal memuat'), findsOneWidget);
      },
    );

    testWidgets(
      'Reduced Motion (disableAnimations: true) menonaktifkan jeda dan animasi stagger',
      (tester) async {
        var loading = true;
        late StateSetter setHostState;

        await tester.pumpWidget(
          wrapApp(
            disableAnimations: true,
            StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return SkeletonCascadeSwitcher(
                  isLoading: loading,
                  skeleton: const Text('SK_A11Y', key: ValueKey('sk_a11y')),
                  child: Column(
                    children: const [
                      StaggerCascadeItem(
                        index: 0,
                        child: Text('A11y 0', key: ValueKey('a0')),
                      ),
                      StaggerCascadeItem(
                        index: 3,
                        child: Text('A11y 3', key: ValueKey('a3')),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );

        setHostState(() => loading = false);
        await tester.pump();

        expect(find.byKey(const ValueKey('sk_a11y')), findsNothing);
        expect(find.text('A11y 0'), findsOneWidget);
        expect(find.text('A11y 3'), findsOneWidget);
        final op3 = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('a3')),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(op3.opacity, 1.0);
      },
    );

    testWidgets(
      'rebuild induk setelah gelombang selesai tidak mereset State anak stateful',
      (tester) async {
        var loading = true;
        var parentTick = 0;
        var childInitCount = 0;
        late StateSetter setHostState;

        await tester.pumpWidget(
          wrapApp(
            StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return SkeletonCascadeSwitcher(
                  isLoading: loading,
                  skeleton: const Text('SK_ST', key: ValueKey('sk_st')),
                  child: StaggerCascadeItem(
                    index: 0,
                    child: _StatefulCounterProbe(
                      label: 'tick:$parentTick',
                      onInit: () => childInitCount++,
                    ),
                  ),
                );
              },
            ),
          ),
        );

        setHostState(() => loading = false);
        await tester.pumpAndSettle();
        expect(childInitCount, 1);

        // Rebuild host setelah t == 1.0: State anak wajib tetap terjaga!
        setHostState(() => parentTick = 1);
        await tester.pump();
        expect(childInitCount, 1);
        expect(find.text('tick:1'), findsOneWidget);
      },
    );
  });
}

class _StatefulCounterProbe extends StatefulWidget {
  const _StatefulCounterProbe({
    required this.label,
    required this.onInit,
  });

  final String label;
  final VoidCallback onInit;

  @override
  State<_StatefulCounterProbe> createState() => _StatefulCounterProbeState();
}

class _StatefulCounterProbeState extends State<_StatefulCounterProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => Text(widget.label);
}
