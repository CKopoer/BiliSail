import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';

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
    this.onChanged,
    this.maxLength,
    this.helperText,
    this.autovalidateMode,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled, autofocus, multiline;
  final TextInputType? keyboardType;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final int? maxLength;
  final String? helperText;
  final AutovalidateMode? autovalidateMode;

  @override
  Widget build(BuildContext context) => FormField<String>(
    enabled: enabled,
    initialValue: controller.text,
    autovalidateMode: autovalidateMode,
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
            maxLength: maxLength,
            onChanged: (value) {
              field.didChange(value);
              onChanged?.call(value);
            },
            keyboardType: keyboardType,
          )
        else
          Text(controller.text, maxLines: 2, overflow: TextOverflow.ellipsis),
        if (helperText case final hint?) Text(hint),
        if (field.errorText case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
  );
}

/// Preserve the original field key, validation and submit action. On TV, the
/// editor only updates this form's draft. The enclosing dialog still owns Save.
Widget adaptiveTextFormField(
  BuildContext context, {
  Key? key,
  required TextEditingController controller,
  required InputDecoration decoration,
  String? televisionLabel,
  bool enabled = true,
  bool autofocus = false,
  bool autocorrect = true,
  bool enableSuggestions = true,
  TextInputType? keyboardType,
  TextInputAction? textInputAction,
  List<TextInputFormatter>? inputFormatters,
  AutovalidateMode? autovalidateMode,
  int? maxLength,
  int? minLines,
  int maxLines = 1,
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onFieldSubmitted,
  FormFieldValidator<String>? validator,
}) {
  if (!TelevisionScope.active(context)) {
    return TextFormField(
      key: key,
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      keyboardType: keyboardType,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      textInputAction: textInputAction,
      inputFormatters: inputFormatters,
      autovalidateMode: autovalidateMode,
      maxLength: maxLength,
      minLines: minLines,
      maxLines: maxLines,
      decoration: decoration,
      onChanged: onChanged,
      onFieldSubmitted: onFieldSubmitted,
      validator: validator,
    );
  }
  final label = televisionLabel ?? decoration.labelText ?? '编辑';
  return TelevisionFormField(
    key: key,
    controller: controller,
    label: decoration.suffixText == null
        ? label
        : '$label（${decoration.suffixText}）',
    enabled: enabled,
    autofocus: autofocus,
    multiline: maxLines > 1,
    keyboardType: keyboardType,
    maxLength: maxLength,
    helperText: decoration.helperText,
    autovalidateMode: autovalidateMode,
    onChanged: onChanged,
    validator: validator,
  );
}
