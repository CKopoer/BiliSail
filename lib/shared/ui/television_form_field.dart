import 'package:material_ui/material_ui.dart';

import 'television_text_field.dart';

/// Keeps the outer form's validation and submit action separate from the
/// modal editor. An expired account removes the editable child immediately.
class TelevisionFormField extends StatelessWidget {
  const TelevisionFormField({
    super.key,
    required this.controller,
    required this.label,
    this.enabled = true,
    this.autofocus = false,
    this.multiline = false,
    this.keyboardType,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled, autofocus, multiline;
  final TextInputType? keyboardType;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) => FormField<String>(
    enabled: enabled,
    validator: (_) => validator?.call(controller.text),
    builder: (field) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label),
        if (enabled)
          TelevisionTextField(
            controller: controller,
            autofocus: autofocus,
            label: label,
            multiline: multiline,
            keyboardType: keyboardType,
          )
        else
          Text(controller.text, maxLines: 2, overflow: TextOverflow.ellipsis),
        if (field.errorText case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
  );
}
