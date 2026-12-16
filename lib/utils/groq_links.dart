import 'package:flutter/material.dart';
import 'package:klippod/utils/api_key_link.dart';

const groqApiKeysUrl = 'https://console.groq.com/keys';

Future<void> openGroqApiKeys(BuildContext context) =>
    openApiKeyLink(context, groqApiKeysUrl);
