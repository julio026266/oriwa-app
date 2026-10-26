import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase project the apps talk to. Override at build time with
///   --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
/// The anon key is public by design: row-level security protects the data.
const kSupabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://gwjjqlltsbmsoyxjanvb.supabase.co',
);
const kSupabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue:
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imd3ampxbGx0c2Jtc295eGphbnZiIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTMwMDk3MzEsImV4cCI6MjEwODU4NTczMX0.ky2lo8as4rD7Xidweit8PW-LRtgph7ZFVo8vB1xrJeU',
);

/// Call once from main() before runApp().
Future<void> initOriwa() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: kSupabaseUrl, anonKey: kSupabaseAnonKey);
}

// Brand colours shared by the three apps.
const kBrand = Color(0xFF0E4D3A);
const kBrand2 = Color(0xFF13694E);
const kAccent = Color(0xFFF5A623);
const kAccentInk = Color(0xFF3A2A00);
const kGood = Color(0xFF1F9D57);
const kBad = Color(0xFFD6453D);
const kWarn = Color(0xFFB07D00);

ThemeData oriwaTheme() => ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: kBrand),
      scaffoldBackgroundColor: const Color(0xFFF2F5F1),
    );

/// Launch-market fallback position (Ishaka Town) when GPS is unavailable.
const kIshakaLat = -0.5440;
const kIshakaLng = 30.1375;
