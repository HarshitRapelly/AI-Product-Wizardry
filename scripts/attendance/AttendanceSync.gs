/**
 * AI Product Wizardry — attendance sync (Google Apps Script, bound to the sheet "AI Product Wizardry_Offline Batch 1").
 *
 * Sends the "Attendance" tab to the website (Edge Function "attendance-sync", migration 20261219006800):
 *   - menu "Attendance → Sync to website" (shows a short report), and
 *   - optionally every night at about 10 PM IST ("Attendance → Turn on nightly sync").
 * The sheet stays the master copy: every sync sends the whole grid, so correcting a mark here corrects it on the
 * website at the next sync.
 *
 * Expected layout of the "Attendance" tab:
 *   row 1: session code above each class column (e.g. M1_T1_ST1&2)
 *   row 2: "Full Name", "Student Id", then one class date per column (e.g. "Nov 30", or a real date cell)
 *   row 3+: one student per row: name, college roll number (e.g. N24H01A0378), then Present / Absent per class
 * The website uses a class column only when its date is today or earlier AND at least one student is Present in it.
 *
 * ONE-TIME SETUP (in the sheet):
 *   1. Extensions → Apps Script → paste this whole file into Code.gs → Save.
 *   2. Project Settings (gear icon) → Script properties → add:
 *        ATTENDANCE_SYNC_URL = https://<project-ref>.supabase.co/functions/v1/attendance-sync
 *        ATTENDANCE_SYNC_KEY = <the secret you were given>   (never type it into the sheet itself)
 *   3. Reload the sheet → menu "Attendance" → "Sync to website" → allow the permissions Google asks for.
 *   4. Optional: "Attendance → Turn on nightly sync".
 */

/** @OnlyCurrentDoc */  // the script may read only THIS spreadsheet, not the user's other Google Sheets

var TAB_NAME = 'Attendance';
var FIRST_DATA_ROW = 3;
// Class dates written without a year ("Nov 30") belong to the programme that starts in November 2026:
// November–December → 2026, January–October → 2027.
var PROGRAMME_START_YEAR = 2026;
var PROGRAMME_START_MONTH = 11; // 1 = January
var MONTHS = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, sept: 9, oct: 10, nov: 11, dec: 12 };

function onOpen() {
  SpreadsheetApp.getUi().createMenu('Attendance')
    .addItem('Sync to website', 'syncAttendanceNow')
    .addSeparator()
    .addItem('Turn on nightly sync', 'turnOnNightlySync')
    .addItem('Turn off nightly sync', 'turnOffNightlySync')
    .addToUi();
}

/** Menu: sync now and show the report. */
function syncAttendanceNow() {
  var ui = SpreadsheetApp.getUi();
  try {
    var report = sendAttendance_('button');
    ui.alert('Attendance synced', describeReport_(report), ui.ButtonSet.OK);
  } catch (e) {
    ui.alert('Attendance not synced', String(e.message || e), ui.ButtonSet.OK);
  }
}

/** Nightly trigger target. Problems are written to the Apps Script execution log. */
function nightlyAttendanceSync() {
  var report = sendAttendance_('nightly');
  console.log(describeReport_(report));
}

function turnOnNightlySync() {
  turnOffNightlySync_(true);
  ScriptApp.newTrigger('nightlyAttendanceSync').timeBased().everyDays(1).atHour(22).inTimezone('Asia/Kolkata').create();
  SpreadsheetApp.getUi().alert('Nightly sync is on: every night at about 10 PM IST.');
}

function turnOffNightlySync() {
  var removed = turnOffNightlySync_(false);
  SpreadsheetApp.getUi().alert(removed ? 'Nightly sync is off.' : 'Nightly sync was not on.');
}

function turnOffNightlySync_(quiet) {
  var removed = 0;
  ScriptApp.getProjectTriggers().forEach(function (t) {
    if (t.getHandlerFunction() === 'nightlyAttendanceSync') { ScriptApp.deleteTrigger(t); removed++; }
  });
  return removed;
}

/** Reads the tab, sends it, returns the website's report. Throws a readable error. */
function sendAttendance_(trigger) {
  var props = PropertiesService.getScriptProperties();
  var url = (props.getProperty('ATTENDANCE_SYNC_URL') || '').trim();
  var key = (props.getProperty('ATTENDANCE_SYNC_KEY') || '').trim();
  if (!url || !key) throw new Error('Set ATTENDANCE_SYNC_URL and ATTENDANCE_SYNC_KEY in Project Settings → Script properties first.');

  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(TAB_NAME);
  if (!sheet) throw new Error('No tab named "' + TAB_NAME + '" in this sheet.');
  var lastRow = sheet.getLastRow(), lastCol = sheet.getLastColumn();
  if (lastRow < FIRST_DATA_ROW || lastCol < 3) throw new Error('The ' + TAB_NAME + ' tab has no students or classes yet.');

  var codes = sheet.getRange(1, 1, 1, lastCol).getDisplayValues()[0];
  var headerValues = sheet.getRange(2, 1, 1, lastCol).getValues()[0];
  var headerText = sheet.getRange(2, 1, 1, lastCol).getDisplayValues()[0];

  var rollCol = -1;
  for (var c = 0; c < lastCol; c++) {
    if (String(headerText[c]).trim().toLowerCase().replace(/\s+/g, ' ') === 'student id') { rollCol = c; break; }
  }
  if (rollCol < 0) throw new Error('Row 2 has no "Student Id" column.');

  var classes = [], classCols = [];
  for (var c2 = rollCol + 1; c2 < lastCol; c2++) {
    var iso = toIsoDate_(headerValues[c2], headerText[c2]);
    if (!iso) continue;                       // not a class column
    classes.push({ date: iso, code: String(codes[c2] || '').trim() });
    classCols.push(c2);
  }
  if (classes.length === 0) throw new Error('Row 2 has no class dates after "Student Id".');

  var grid = sheet.getRange(FIRST_DATA_ROW, 1, lastRow - FIRST_DATA_ROW + 1, lastCol).getDisplayValues();
  var rows = [];
  grid.forEach(function (r) {
    var roll = String(r[rollCol] || '').trim();
    if (!roll) return;
    var marks = {};
    classCols.forEach(function (col, i) { marks[classes[i].date] = String(r[col] || '').trim(); });
    rows.push({ roll: roll, marks: marks });
  });

  var res = UrlFetchApp.fetch(url, {
    method: 'post',
    contentType: 'application/json',
    headers: { 'x-attendance-key': key },
    payload: JSON.stringify({ trigger: trigger, classes: classes, rows: rows }),
    muteHttpExceptions: true,
  });
  var status = res.getResponseCode();
  var body = {};
  try { body = JSON.parse(res.getContentText()); } catch (e) { /* not JSON */ }
  if (status === 401) throw new Error('The website refused the key. Check ATTENDANCE_SYNC_KEY in Script properties.');
  if (status !== 200 || !body.ok) throw new Error('The website could not save the attendance (HTTP ' + status + (body.detail ? ': ' + body.detail : '') + '). Try again later.');
  return body.report;
}

/** A date cell (Date object) or text like "Nov 30" / "30 Nov" / "2026-11-30" → "YYYY-MM-DD", else null. */
function toIsoDate_(value, text) {
  if (Object.prototype.toString.call(value) === '[object Date]' && !isNaN(value.getTime())) {
    return Utilities.formatDate(value, 'Asia/Kolkata', 'yyyy-MM-dd');
  }
  var t = String(text || '').trim().toLowerCase().replace(/[,.]/g, ' ').replace(/\s+/g, ' ');
  var m = t.match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
  if (m) return pad_(+m[1], +m[2], +m[3]);
  var month = null, day = null, year = null;
  m = t.match(/^([a-z]+) (\d{1,2})(?: (\d{4}))?$/);            // "nov 30", "nov 30 2026"
  if (m && monthOf_(m[1])) { month = monthOf_(m[1]); day = +m[2]; year = m[3] ? +m[3] : null; }
  if (!month) {
    m = t.match(/^(\d{1,2}) ([a-z]+)(?: (\d{4}))?$/);         // "30 nov", "30 nov 2026"
    if (m && monthOf_(m[2])) { month = monthOf_(m[2]); day = +m[1]; year = m[3] ? +m[3] : null; }
  }
  if (!month || !day || day > 31) return null;
  if (!year) year = month >= PROGRAMME_START_MONTH ? PROGRAMME_START_YEAR : PROGRAMME_START_YEAR + 1;
  return pad_(year, month, day);
}

function monthOf_(word) {
  return MONTHS[word] || MONTHS[word.slice(0, 4)] || MONTHS[word.slice(0, 3)] || null;
}

function pad_(y, m, d) {
  return y + '-' + (m < 10 ? '0' : '') + m + '-' + (d < 10 ? '0' : '') + d;
}

function describeReport_(r) {
  if (!r) return 'No report.';
  var lines = [];
  lines.push('Classes saved: ' + (r.classes_used || []).length + '. Students matched: ' + r.students_matched + '.');
  lines.push('Marks checked: ' + r.marks_saved + ' (new or changed: ' + r.marks_new_or_changed + ').');
  if ((r.classes_skipped_not_taken || []).length) lines.push('Not saved (nobody marked Present yet): ' + r.classes_skipped_not_taken.join(', ') + '.');
  if ((r.classes_skipped_future || []).length) lines.push('Not saved yet (future date): ' + r.classes_skipped_future.join(', ') + '.');
  if ((r.classes_bad_date || []).length) lines.push('Column dates not understood: ' + r.classes_bad_date.join(', ') + '.');
  if ((r.rolls_not_found || []).length) lines.push('Student Ids not found on the website (check the number, or the student\'s profile): ' + r.rolls_not_found.join(', ') + '.');
  if ((r.rolls_ambiguous || []).length) lines.push('Student Ids used by more than one student on the website: ' + r.rolls_ambiguous.join(', ') + '.');
  if ((r.rolls_duplicated_in_sheet || []).length) lines.push('Student Ids that appear twice in this sheet (not saved): ' + r.rolls_duplicated_in_sheet.join(', ') + '.');
  if (r.offline_students_not_in_sheet) lines.push('Offline students on the website who are not in this sheet: ' + r.offline_students_not_in_sheet + '.');
  return lines.join('\n');
}
