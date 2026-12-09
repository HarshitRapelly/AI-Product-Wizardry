// Profile page "edit my details" helpers (src/lib/myDetails.ts): what changed, what is sent, which errors show.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  changedFields, detailsFieldFromServerError, errorsForChanges, normalizeLinkedIn, toDetailsPayload, validateExtraDetails,
  type MyDetailsForm,
} from '../src/lib/myDetails.ts';

const base: MyDetailsForm = {
  fullName: 'Asha Rao', mobile: '9876543210', whatsappSame: '', whatsappNumber: '', dateOfBirth: '2003-03-03', city: 'Kochi',
  college: 'CUSAT', collegeLocation: '', collegeIdNumber: 'OLD-ID/7', collegeEmail: '', degree: 'BCA', degreeOther: '',
  branch: 'Apps', yearOfStudy: '2nd year', semester: '', section: '', collegeBatch: '', graduationYear: '2028', linkedinUrl: '',
};

test('nothing changed → empty payload (spaces, separators and case do not count as changes)', () => {
  const same = { ...base, fullName: '  Asha Rao ', mobile: '98765-43210', city: 'Kochi ' };
  assert.deepEqual(changedFields(base, same), []);
  assert.deepEqual(toDetailsPayload(base, same), {});
  const withMail = { ...base, collegeEmail: 'asha@college.edu' };
  assert.deepEqual(toDetailsPayload(withMail, { ...withMail, collegeEmail: ' Asha@College.EDU ' }), {});
});

test('only changed fields are sent, tidied, in database keys', () => {
  const form = { ...base, fullName: ' Asha R ', mobile: '91234 56789', graduationYear: '2027', semester: '6', section: ' IB01 ' };
  assert.deepEqual(toDetailsPayload(base, form), {
    full_name: 'Asha R', mobile: '9123456789', graduation_year: '2027', semester: '6', section: 'IB01',
  });
});

test('optional details are cleared with null; registration details are never sent empty by accident', () => {
  const filled = { ...base, collegeLocation: 'Hyderabad', semester: '6', linkedinUrl: 'https://www.linkedin.com/in/asha' };
  assert.deepEqual(toDetailsPayload(filled, { ...filled, collegeLocation: ' ', semester: '', linkedinUrl: '' }), {
    college_location: null, semester: null, linkedin_url: null,
  });
});

test('degree and "Other" degree travel together', () => {
  assert.deepEqual(toDetailsPayload(base, { ...base, degree: 'Other', degreeOther: ' B.Des ' }), { degree: 'Other', degree_other: 'B.Des' });
  const other = { ...base, degree: 'Other', degreeOther: 'B.Des' };
  assert.deepEqual(toDetailsPayload(other, { ...other, degreeOther: 'B.Design' }), { degree: 'Other', degree_other: 'B.Design' });
  assert.deepEqual(toDetailsPayload(other, { ...other, degree: 'MBA' }), { degree: 'MBA', degree_other: null });
  assert.deepEqual(toDetailsPayload(base, { ...base, degreeOther: 'typed then switched away' }), {});
});

test('WhatsApp: "same as mobile" and the other number travel together', () => {
  assert.deepEqual(toDetailsPayload(base, { ...base, whatsappSame: 'yes' }), { whatsapp_same_as_mobile: true, whatsapp_number: null });
  assert.deepEqual(toDetailsPayload(base, { ...base, whatsappSame: 'no', whatsappNumber: '91234-56789' }),
    { whatsapp_same_as_mobile: false, whatsapp_number: '9123456789' });
  const other = { ...base, whatsappSame: 'no' as const, whatsappNumber: '9123456789' };
  assert.deepEqual(toDetailsPayload(other, { ...other, whatsappSame: 'yes' }), { whatsapp_same_as_mobile: true, whatsapp_number: null });
  // a number typed while "Yes" is chosen is not a change
  const yes = { ...base, whatsappSame: 'yes' as const };
  assert.deepEqual(toDetailsPayload(yes, { ...yes, whatsappNumber: '9000000000' }), {});
});

test('LinkedIn links are tidied: tracking parameters removed, https added', () => {
  assert.equal(normalizeLinkedIn('https://www.linkedin.com/in/harshitrapelly?utm_source=share&utm_medium=android_app'),
    'https://www.linkedin.com/in/harshitrapelly');
  assert.equal(normalizeLinkedIn('linkedin.com/in/asha-rao/'), 'https://linkedin.com/in/asha-rao/');
  assert.equal(normalizeLinkedIn('http://WWW.LinkedIn.com/in/Asha#top'), 'https://www.linkedin.com/in/Asha');
  assert.equal(normalizeLinkedIn('   '), '');
  assert.deepEqual(toDetailsPayload(base, { ...base, linkedinUrl: 'www.linkedin.com/in/asha?trk=x' }), {
    linkedin_url: 'https://www.linkedin.com/in/asha',
  });
});

test('extra-detail rules', () => {
  assert.deepEqual(validateExtraDetails(base), {});
  const e = validateExtraDetails({
    ...base, whatsappSame: 'no', whatsappNumber: '12345', collegeEmail: 'not-an-email', semester: '11', section: '-IB',
    linkedinUrl: 'https://example.com/in/asha', collegeBatch: 'b'.repeat(61), collegeLocation: 'l'.repeat(161),
  });
  assert.deepEqual(Object.keys(e).sort(), ['collegeBatch', 'collegeEmail', 'collegeLocation', 'linkedinUrl', 'section', 'semester', 'whatsappNumber']);
  assert.equal(validateExtraDetails({ ...base, whatsappSame: 'no' }).whatsappNumber, 'Enter your WhatsApp number');
  assert.deepEqual(validateExtraDetails({ ...base, linkedinUrl: 'linkedin.com/in/asha?utm_source=share', section: 'IB01', semester: '6' }), {});
});

test('errors show only for changed fields, so an old College ID never blocks other edits', () => {
  const errors = { collegeIdNumber: 'Remove symbols.', city: 'City is required', degreeOther: 'Tell us your degree', whatsappNumber: 'Enter your WhatsApp number' };
  assert.deepEqual(errorsForChanges(errors, ['fullName']), {});
  assert.deepEqual(errorsForChanges(errors, ['city', 'collegeIdNumber']), { city: 'City is required', collegeIdNumber: 'Remove symbols.' });
  assert.deepEqual(errorsForChanges(errors, ['degree']), { degreeOther: 'Tell us your degree' });
  assert.deepEqual(errorsForChanges(errors, ['whatsappSame']), { whatsappNumber: 'Enter your WhatsApp number' });
});

test('database errors map back to the form field', () => {
  assert.equal(detailsFieldFromServerError('invalid_details:college_id_number'), 'collegeIdNumber');
  assert.equal(detailsFieldFromServerError('invalid_details:whatsapp_number'), 'whatsappNumber');
  assert.equal(detailsFieldFromServerError('invalid_details:linkedin_url'), 'linkedinUrl');
  assert.equal(detailsFieldFromServerError('invalid_details:payload'), null);
  assert.equal(detailsFieldFromServerError('registration_required: complete your registration first'), null);
});
