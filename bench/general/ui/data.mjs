// Public facts for the offline reading fixture. URL slugs also form the complete
// allowlist for the optional, read-only Web mode.
export const films = [
  ['Dune', 'Dune_(2021_film)', 'Paul Atreides', 'Timothée Chalamet', 'Lady Jessica', 'Rebecca Ferguson'],
  ['Arrival', 'Arrival_(film)', 'Louise Banks', 'Amy Adams', 'Ian Donnelly', 'Jeremy Renner'],
  ['Inception', 'Inception', 'Arthur', 'Joseph Gordon-Levitt', 'Mal', 'Marion Cotillard'],
  ['Gravity', 'Gravity_(2013_film)', 'Ryan Stone', 'Sandra Bullock', 'Matt Kowalski', 'George Clooney'],
  ['The Matrix', 'The_Matrix', 'Neo', 'Keanu Reeves', 'Morpheus', 'Laurence Fishburne'],
  ['The Martian', 'The_Martian_(film)', 'Mark Watney', 'Matt Damon', 'Melissa Lewis', 'Jessica Chastain'],
  ['Interstellar', 'Interstellar_(film)', 'John Brand', 'Michael Caine', 'Donald', 'John Lithgow'],
  ['Jurassic Park', 'Jurassic_Park_(film)', 'Alan Grant', 'Sam Neill', 'Ellie Sattler', 'Laura Dern'],
].map(([title, slug, r1, a1, r2, a2]) => ({
  title,
  slug,
  cast: [
    [r1, a1],
    [r2, a2],
  ],
}))

/** @type {[string, number, number, string][]} */
export const places = [
  ['Harbor', -170, -145, 'HB-09'],
  ['Library', 22, -164, 'LB-18'],
  ['Museum', 164, -85, 'MU-36'],
  ['Botanic Park', -162, 7, 'BP-82'],
  ['Aquarium', -64, 113, 'AQ-11'],
  ['Central Hall', 116, 139, 'CH-97'],
  ['East Dock', 174, 32, 'ED-62'],
  ['West Gate', -195, 166, 'WG-12'],
  ['Cedar Lake', 305, 97, 'CL-21'],
  ['Zoo', 420, -150, 'ZO-02'],
  ['Civic Square', -341, 71, 'CS-15'],
  ['Old Mill', -529, 152, 'OM-65'],
  ['Ferry Port', 233, 441, 'FP-53'],
  ['Art School', 100, -500, 'AS-44'],
  ['City Farm', 44, -400, 'CF-42'],
  ['Canyon', -427, 450, 'CN-66'],
  ['North Pier', 72, -700, 'NP-71'],
  ['Hilltop', 303, -303, 'HT-48'],
]
export const names = [
  'Sam Lee',
  'Riley Tran',
  'Alex Nguyen',
  'Robin Hill',
  'Casey Miller',
  'Taylor Wong',
  'Jamie Bell',
  'Cameron Davis',
]
export const items = ['Beacon', 'Canyon', 'Dawn', 'Field', 'Horizon', 'Meadow', 'Ridge', 'Summit']
export const labels = [
  'High contrast',
  'Large text',
  'Dark mode',
  'Show clock',
  'Key sounds',
  'Music',
  'Voice feedback',
  'Stereo',
]
export const folders = ['Summer', 'Summer archive', 'Work', 'Workshop']
export const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']
export const times = ['09:00', '10:15', '11:30', '12:00', '13:30', '14:15', '16:00', '17:45']
export const files = [
  'Outline.txt',
  'Outline copy.txt',
  'Trip.jpg',
  'Trip.jpg.bak',
  'Budget.csv',
  'Budget.csv.old',
  'Notes.md',
  'Notes-v2.md',
]
