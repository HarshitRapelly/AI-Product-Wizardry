import React from 'react';
import { MODULE2_ID, ModuleHubPage } from '../../components/curriculum/Module0HubPage';

/**
 * Module 2 (offline / campus portal): the shared Supabase-backed module hub, like Modules 0 and 1.
 * Lessons are slide decks with quizzes (20261218006100, 20261218006200). The route wraps it in ModuleLockGate, and
 * the database serves Module 2 lessons and slides only to students for whom Module 2 is open and Module 1 complete.
 */
export const OfflineModule2: React.FC = () => <ModuleHubPage mode="offline" moduleId={MODULE2_ID} />;
