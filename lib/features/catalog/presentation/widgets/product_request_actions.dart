import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../buyer/application/buyer_providers.dart';
import '../../../buyer/domain/entities/buyer_models.dart';
import '../../../../core/i18n/app_words.dart';

class ProductRequestActions extends ConsumerWidget {
  const ProductRequestActions({this.compact = false, super.key});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    String t(String en, String telugu) => te ? telugu : askodoxInWords(en);
    void show(String message) => ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

    final request = FilledButton.icon(
      onPressed: () {
        ref.read(buyerRepositoryProvider).saveRequest(
              BuyerProductRequest(
                id: DateTime.now().microsecondsSinceEpoch.toString(),
                productName: t('Requested product', 'అడిగిన వస్తువు'),
                createdAt: DateTime.now(),
              ),
            );
        show(t('Product request saved locally.', 'వస్తువు రిక్వెస్ట్ ఈ ఫోన్‌లో సేవ్ అయింది.'));
      },
      icon: const Icon(Icons.add_shopping_cart),
      label: Text(t('Request Product', 'ఈ వస్తువు కావాలి')),
    );

    final upload = OutlinedButton.icon(
      onPressed: () => show(t(
        'Product image upload is a placeholder.',
        'వస్తువు ఫోటో పెట్టడం ఇప్పుడు డెమో మాత్రమే.',
      )),
      icon: const Icon(Icons.add_a_photo_outlined),
      label: Text(t('Upload Product Image', 'వస్తువు ఫోటో పెట్టండి')),
    );

    final watch = OutlinedButton.icon(
      onPressed: () => show(t('Added to watchlist', 'వాచ్‌లిస్ట్‌కు చేర్చాను')),
      icon: const Icon(Icons.favorite_border),
      label: Text(t('Add to Watchlist', 'వాచ్‌లిస్ట్‌కు జోడించండి')),
    );

    final notify = OutlinedButton.icon(
      onPressed: () => show(t('Notifications enabled', 'నోటిఫికేషన్లు ఆన్ అయ్యాయి')),
      icon: const Icon(Icons.notifications_active_outlined),
      label: Text(t('Notify Me', 'నాకు చెప్పు')),
    );

    final children = [request, upload, watch, notify];
    return compact
        ? Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: children,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children
                .expand((element) => [element, const SizedBox(height: 10)])
                .toList(),
          );
  }
}
