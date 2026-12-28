#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p dist
python3 -B test_cloud_storage.py
python3 -B maintenance/h3/test_fetch_models.py
python3 -B test_qwen_voice.py
swiftc -DTESTING -parse-as-library Engine.swift ScreenReplay.swift ScienceKit.swift Science.swift SciencePlay.swift Evolution.swift EvolutionLab.swift LabReport.swift EvolutionView.swift H3Writing.swift H3Acceleration.swift DirectNetwork.swift NetworkMeter.swift Production.swift Quality.swift StillFeedback.swift PictureAcceptance.swift ImageReview.swift PortraitStyle.swift PortraitSet.swift RepairStages.swift ShotRouting.swift SmartDispatch.swift StillCandidates.swift DirectorRouting.swift ReferenceStudio.swift ReferencePanel.swift ShotEnd.swift ActionEvidence.swift ActionRehearsal.swift MotionRepair.swift Wardrobe.swift MaskPainter.swift Tone.swift TaskCenter.swift ShotProgress.swift ProjectResources.swift AutoFilm.swift ShotDoctor.swift Recovery.swift FilmWriting.swift ContinuityPlan.swift JoinReview.swift PromptInspector.swift PromptDelivery.swift CloudMirror.swift SceneEdit.swift Cinema.swift Looks.swift Workspace.swift FilmTools.swift Voices.swift VoiceLibrary.swift Series.swift DirectorView.swift CaptionGuard.swift EditingRoom.swift Mix.swift ShotEditor.swift WorkflowInfo.swift Creation.swift Publishing.swift PostStatus.swift Imitation.swift WriterModels.swift Tunnel.swift Storage.swift CloudArchive.swift Cloud.swift Maintenance.swift IdleGuard.swift Idle.swift Automation.swift Studio.swift CloudTests.swift PostTests.swift PowerPanel.swift FilmPanel.swift PostBrowser.swift PostCenter.swift Gallery.swift GalleryShots.swift AssetPreview.swift GalleryEdit.swift GalleryTests.swift SeriesTests.swift GuideTests.swift DispatchTests.swift WorkspaceTests.swift PipelineAudit.swift ShotPlanning.swift RepairLadder.swift ShotGraph.swift DeliveryGate.swift LearningLoop.swift App.swift Tests.swift -o dist/tests
dist/tests --ports-test
dist/tests --task-hub-test
node smoke.mjs "${1:-../../RunComfy迁移/实跑/RC-Canoe-Film_00001-audio.mp4}"
node post-forms-test.cjs
node profile-test.mjs
