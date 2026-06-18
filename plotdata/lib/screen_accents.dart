import 'package:flutter/material.dart';

/// Per-screen accent colours used to keep the visually similar list screens
/// (Projects vs Sites) clearly distinct at a glance. Each is applied to that
/// screen's app bar, FAB and list-tile leading icon. Both are chosen to read
/// with white foreground text and to complement the SMASH-blue seed
/// (`0xFF5298ED`) and the cream scaffold below.

/// Shared cream scaffold background used by the list screens.
const Color kScaffoldCream = Color(0xFFECF0DC);

/// Projects screen — the SMASH blue, the app's primary brand colour.
const Color kProjectsAccent = Color(0xFF5298ED);

/// Sites screen — a complementary teal-green (also a nod to the plants the
/// sites contain), distinct enough from the blue to tell the screens apart.
const Color kSitesAccent = Color(0xFF2E8B7A);
