#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$work/portable.swift" <<'PY'
from pathlib import Path
import sys
s = Path('LinguaBridge/MediaTranslationView.swift').read_text()
begin = s.index('// CLUSTER-C-PORTABLE-BEGIN')
end = s.index('// CLUSTER-C-PORTABLE-END')
Path(sys.argv[1]).write_text(s[begin:end] + '\n')
PY
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  "$work/portable.swift" Tests/R4B2ResumeOrchestratorSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
import re
sub = Path('LinguaBridge/MediaSubtitle.swift').read_text()
view = Path('LinguaBridge/MediaTranslationView.swift').read_text()
portable = view[view.index('// CLUSTER-C-PORTABLE-BEGIN'):view.index('// CLUSTER-C-PORTABLE-END')]
resume_job = view[view.index('private func resumeJob'):]
resume_job = resume_job[:resume_job.index('\n  private func prepareExport')]
job_resume = view[view.index('func resumeFromManifest'):]
job_resume = job_resume[:job_resume.index('\n  private func segmentLabel')]
continue_slice = resume_job
checks = [
  ('orchestrator is production portable code', 'enum MediaResumeOrchestrator' in portable),
  ('orchestrator uses production resolver', 'FeatureTranslationEngine.resolve' in portable),
  ('orchestrator exit gates outbound', 'static func perform' in portable and 'outbound(' in portable),
  ('job resumes through orchestrator exit', 'MediaResumeOrchestrator.perform' in job_resume),
  ('job no longer self-compares manifest engine', 'resolveEngine(manifest.plan)' not in job_resume and 'manifest.plan.engineKind == "apple" { resolvedEngine = .apple }' not in job_resume),
  ('view captures real selection before resume', resume_job.index('let selection = engineSelection.wrappedValue') < resume_job.index('job.resumeFromManifest')),
  ('view never rewrites selection before gate', 'engineSelection.wrappedValue =' not in resume_job),
  ('view passes real selection to job', 'selection: selection' in resume_job),
  ('no automatic consent assignment on resume paths', not re.search(r'consentedEngine = [^=]', continue_slice)),
  ('consent switch read for consistent resume', 'cloudConsent:' in resume_job and 'consentedEngine == resolvedEngine' in resume_job),
  ('explicit original-configuration choice wired', 'useOriginalConfiguration' in view and '按原配置继续' in view),
  ('explicit reauthorization choice wired', 'useCurrentConfiguration' in view and '重新授权' in view),
  ('presentation shows original and current scope/model', 'resumePresentation' in view and '.scope' in view and '.model' in view),
  ('presentation state published by job', 'resumePresentation' in job_resume or 'resumePresentation' in view),
  ('reauthorized snapshot switches engine kind', 'next.engineKind = current.engineKind' in sub),
  ('reauthorized snapshot forces apple on-device', 'current.engineKind == "apple"' in sub and 'next.onDevice = true' in sub),
  ('apple resume forces on-device in orchestrator', 'requiresOnDeviceSpeech' in portable),
  ('honest resume wording kept', '不会自动改用新配置' in view),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R4 P1-B source wiring checks (not native runtime)')
PY
