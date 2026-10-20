// Oriwa Host — seed Bushenyi–Ishaka captains for local testing.
// Run after `npm install`:  node src/seed.js
import { randomUUID } from 'node:crypto';
import { SqliteStore } from './store-sqlite.js';

const id = (p) => p + randomUUID().replace(/-/g, '').slice(0, 12);
const store = new SqliteStore();

// Positions around Bushenyi–Ishaka Municipality (Western Uganda).
const captains = [
  { name: 'Tumusiime Allan',  product: 'boda', plate: 'UFR 221K', helmet: 'ISH-012', lat: -0.5442, lng: 30.1378, wallet: 9000 },
  { name: 'Natukunda Grace',  product: 'boda', plate: 'UEX 889C', helmet: 'ISH-047', lat: -0.5461, lng: 30.1409, wallet: 6500 },
  { name: 'Mugisha Robert',   product: 'car',  plate: 'UBG 310T', helmet: null,      lat: -0.5388, lng: 30.1848, wallet: 12000 },
  { name: 'Ahimbisibwe Joel', product: 'boda', plate: 'UAX 552Z', helmet: 'BUSH-103', lat: -0.5372, lng: 30.1872, wallet: 2000 },
  { name: 'Kyomuhendo Faith', product: 'boda', plate: 'UFP 177B', helmet: 'BUSH-076', lat: -0.5305, lng: 30.1655, wallet: 8000 },
  { name: 'Byaruhanga Paul',  product: 'car',  plate: 'UBH 404Q', helmet: null,      lat: -0.5420, lng: 30.1600, wallet: 15000 },
];

for (const c of captains) {
  store.captains.create({
    id: id('cap_'), name: c.name, phone: null, product: c.product, plate: c.plate,
    helmet: c.helmet, status: 'online', lat: c.lat, lng: c.lng, rating: 4.8, wallet: c.wallet,
    updated_at: Date.now(), created_at: Date.now(),
  });
}
store.riders.create({ id: 'rdr_demo', name: 'Demo Rider', phone: null, created_at: Date.now() });

console.log(`Seeded ${captains.length} online captains in Bushenyi–Ishaka + 1 demo rider (rdr_demo).`);
