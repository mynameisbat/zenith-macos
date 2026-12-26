const modes = {
  capture: { note: 'Capture the selected region for annotation.' },
  text: { type: 'Recognized text', value: 'Ridgeline · 2,846 m', note: 'Read the lettering inside the selection.' },
  history: { type: 'Clipboard history', value: 'Ridgeline · 2,846 m', note: 'Recall the extracted text from your history.' }
};

function showMode(mode) {
  const state = modes[mode];
  document.querySelector('.surface').dataset.mode = mode;
  document.querySelector('.preview-result').hidden = !state.value;
  document.querySelector('#result-type').textContent = state.type || '';
  document.querySelector('#result-value').textContent = state.value || '';
  document.querySelector('#preview-note').textContent = state.note;
}

const controls = document.querySelector('.modes');
controls.addEventListener('change', event => showMode(event.target.value));
showMode(controls.querySelector(':checked').value);
