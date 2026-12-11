/**
 * Parkify – Smart Parking Survey: builds the complete Google Form.
 *
 * HOW TO USE
 * 1. Go to https://script.google.com and click "New project".
 * 2. Delete the sample code, paste this whole file, and click Save.
 * 3. Pick "createParkifySurvey" in the function box and click Run.
 * 4. Allow the permissions it asks for (it creates the form and a sheet in YOUR Drive).
 * 5. Open View > Logs (or the Execution log) to get the edit link and the link to share.
 */
function createParkifySurvey() {
  var form = FormApp.create('Smart Parking Survey – Help Us Build Parkify');
  form.setDescription(
    'We are a group of 3 students building Parkify, a smart parking management system, ' +
    'for our Database Management Systems course. This survey takes about 3 minutes. ' +
    'Responses are anonymous and used only for this course project.');
  form.setCollectEmail(false);
  form.setProgressBar(true);
  form.setAllowResponseEdits(false);
  form.setLimitOneResponsePerUser(false);
  form.setConfirmationMessage('Thank you! Your answers will help us design Parkify.');

  // ---------------- Section 1: About you ----------------
  form.addSectionHeaderItem().setTitle('Section 1 – About You');

  form.addMultipleChoiceItem()
    .setTitle('What is your age group?')
    .setChoiceValues(['Under 18', '18–24', '25–34', '35–49', '50 or above'])
    .setRequired(true);

  form.addMultipleChoiceItem()
    .setTitle('What is your occupation?')
    .setChoiceValues(['Student', 'Employed', 'Self-employed / Business'])
    .showOtherOption(true)
    .setRequired(true);

  // Q3 gets its choices later, once the section it jumps to exists
  var vehicleQ = form.addMultipleChoiceItem()
    .setTitle('Which vehicle do you use most often?')
    .setRequired(true);

  form.addMultipleChoiceItem()
    .setTitle('How often do you need to park in public or paid parking?')
    .setChoiceValues(['Daily', 'A few times a week', 'A few times a month', 'Rarely'])
    .setRequired(true);

  // ---------------- Section 2: Problems ----------------
  form.addPageBreakItem().setTitle('Section 2 – Problems You Face Today');

  form.addMultipleChoiceItem()
    .setTitle('On average, how long does it take you to find a parking spot?')
    .setChoiceValues(['Less than 5 minutes', '5–10 minutes', '10–20 minutes', 'More than 20 minutes'])
    .setRequired(true);

  form.addCheckboxItem()
    .setTitle('Which problems have you faced while parking? (select all that apply)')
    .setChoiceValues([
      'No free spots available',
      'Not knowing whether a lot is full before arriving',
      'Long queues at entry/exit',
      'Unclear or unfair pricing',
      'Only cash payment accepted',
      'Lost parking ticket',
      'Difficulty finding my vehicle after parking',
      'Security / safety concerns',
      'No EV charging spots'])
    .showOtherOption(true)
    .setRequired(true);

  form.addScaleItem()
    .setTitle('How frustrating is parking in your area?')
    .setBounds(1, 5)
    .setLabels('Not frustrating at all', 'Extremely frustrating')
    .setRequired(true);

  form.addMultipleChoiceItem()
    .setTitle('Have you ever been late to an appointment, class, or work because of parking?')
    .setChoiceValues(['Yes, often', 'Yes, occasionally', 'No'])
    .setRequired(true);

  form.addParagraphTextItem()
    .setTitle('Describe your worst parking experience.');

  // ---------------- Section 3: Features ----------------
  form.addPageBreakItem().setTitle('Section 3 – Features of a Smart Parking System');

  form.addGridItem()
    .setTitle('How useful would these features be to you?')
    .setRows([
      'Real-time view of available spots',
      'Reserving a spot in advance',
      'Online / mobile payment',
      'Automatic entry/exit by number plate',
      'Price shown before parking',
      'Parking history and digital receipts',
      'Reminders before my reservation ends',
      'EV charging spot booking',
      'Navigation to my reserved spot'])
    .setColumns(['Not useful', 'Slightly useful', 'Useful', 'Very useful'])
    .setRequired(true);

  form.addCheckboxItem()
    .setTitle('Which payment method would you prefer?')
    .setChoiceValues(['Cash', 'Debit/Credit card', 'Mobile banking / Mobile wallet', 'Prepaid parking wallet'])
    .setRequired(true);

  form.addMultipleChoiceItem()
    .setTitle('Would you pay a small extra fee to reserve a spot in advance?')
    .setChoiceValues(['Yes', 'Maybe, depending on the price', 'No'])
    .setRequired(true);

  form.addMultipleChoiceItem()
    .setTitle('If you reserve a spot but stay longer than booked, what is a fair policy?')
    .setChoiceValues([
      'Normal hourly rate for the extra time',
      'A higher rate (penalty) for the extra time',
      'A fixed fine',
      'A grace period, then a penalty'])
    .setRequired(true);

  form.addCheckboxItem()
    .setTitle('What concerns would you have about using a smart parking app?')
    .setChoiceValues([
      'Privacy of my location / vehicle data',
      'Payment security',
      'App or sensor not working correctly',
      'Needing internet access',
      'Hard to use',
      'None'])
    .showOtherOption(true);

  // ---------------- Section 4: Final thoughts ----------------
  var finalSection = form.addPageBreakItem().setTitle('Section 4 – Final Thoughts');

  form.addScaleItem()
    .setTitle('How likely are you to use a smart parking system like Parkify?')
    .setBounds(1, 10)
    .setLabels('Not likely at all', 'Extremely likely')
    .setRequired(true);

  form.addTextItem()
    .setTitle('What one feature would make you choose Parkify over regular parking?');

  form.addParagraphTextItem()
    .setTitle('Any other suggestions or comments?');

  // Q3 branching: people without a vehicle skip straight to Section 4
  vehicleQ.setChoices([
    vehicleQ.createChoice('Motorbike / Scooter', FormApp.PageNavigationType.CONTINUE),
    vehicleQ.createChoice('Car', FormApp.PageNavigationType.CONTINUE),
    vehicleQ.createChoice('SUV / Van', FormApp.PageNavigationType.CONTINUE),
    vehicleQ.createChoice('Electric vehicle', FormApp.PageNavigationType.CONTINUE),
    vehicleQ.createChoice("I don't own a vehicle", finalSection)
  ]);

  // Collect responses in a Google Sheet for the report's charts
  var sheet = SpreadsheetApp.create('Parkify Survey – Responses');
  form.setDestination(FormApp.DestinationType.SPREADSHEET, sheet.getId());

  Logger.log('Edit the form:   ' + form.getEditUrl());
  Logger.log('Share this link: ' + form.getPublishedUrl());
  Logger.log('Responses sheet: ' + sheet.getUrl());
}
