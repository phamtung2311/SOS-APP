// Re-export production models and services for E2E and unit test suites
export 'package:sos_safe_family/data/models/ai_risk_assessment.dart';
export 'package:sos_safe_family/data/services/ai_risk_analysis_service.dart';
export 'package:sos_safe_family/data/models/journey_session.dart';
export 'package:sos_safe_family/data/services/journey_stream_service.dart';
export 'package:sos_safe_family/main.dart' show SOSFamilyApp;

import 'package:sos_safe_family/data/services/ai_risk_analysis_service.dart';
import 'package:sos_safe_family/data/services/journey_stream_service.dart';

/// Bí danh DefaultAiRiskAnalysisService trỏ tới production AiRiskAnalysisService
typedef DefaultAiRiskAnalysisService = AiRiskAnalysisService;

/// Bí danh DefaultJourneyStreamService trỏ tới production JourneyStreamService
typedef DefaultJourneyStreamService = JourneyStreamService;
