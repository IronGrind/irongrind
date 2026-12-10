function createFacultyStaffWaiver() {
  const form = FormApp.create('Faculty and Staff Waiver and Release of Liability Form', false);
  form.setDescription([
    'This form records your voluntary participation in [Activity Name], organized by [Institution or Organizing Office] on [Date] at [Venue]. It also acknowledges the potential risks and responsibilities associated with the activity.',
    'Before submitting, please read the waiver statement on the next page. By submitting this form, you confirm that you have read and understood its terms, including the stated limitations of liability of the institution and organizers.'
  ].join('\n\n'));

  form.addTextItem().setTitle('Full Name (First Name, Middle Initial, Last Name)').setRequired(true);
  form.addTextItem().setTitle('College, Department, or Office').setRequired(true);
  form.addMultipleChoiceItem()
    .setTitle('Personnel Category')
    .setChoiceValues(['Faculty', 'Staff'])
    .setRequired(true);
  form.addTextItem().setTitle('Position or Designation').setRequired(true);
  form.addParagraphTextItem().setTitle('Complete Residential Address').setRequired(true);
  form.addTextItem().setTitle('Contact Number').setRequired(true);

  form.addPageBreakItem()
    .setTitle('Waiver and Consent')
    .setHelpText('[Insert the waiver statement and add the consent question from the original form before publishing.]');

  console.log(form.getEditUrl());
}
