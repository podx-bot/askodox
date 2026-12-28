import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'widgets/product_request_actions.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';

class ProductNotFoundScreen extends StatelessWidget {
  const ProductNotFoundScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    String t(String en, String telugu) => te ? telugu : askodoxInWords(en);
    return Scaffold(
      appBar: AskodoxAppBar(
        leading: IconButton(tooltip: askodoxIconTip(Icons.arrow_back), 
          onPressed: () => context.canPop() ? context.pop() : context.go('/search'),
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text(t('Product not found', 'ఈ వస్తువు దొరకలేదు')),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 132,
                    height: 132,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.manage_search_rounded, size: 68),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    t(
                      'This product is not available in the ASKODOX catalog yet.',
                      'ఈ వస్తువు ఇంకా ASKODOX కేటలాగ్‌లో లేదు.',
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    t(
                      'Tell us what you’re looking for. A photo helps local sellers identify it faster.',
                      'మీకు ఏం కావాలో చెప్పండి. ఫోటో ఉంటే దగ్గరి సెల్లర్లు త్వరగా గుర్తుపడతారు.',
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 28),
                  const ProductRequestActions(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
