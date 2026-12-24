#!/usr/bin/env node
/**
 * Repeatable seed & cleanup script for 5 Portland, OR mock artist accounts.
 * Zero external npm dependencies — uses Node's built-in fetch + gcloud OAuth token
 * against the official Cloud Firestore and Cloud Storage REST APIs.
 *
 * Usage:
 *   node tool/seed_mock_artists.mjs          # Upload 30 images to Storage + seed 5 artists in Firestore
 *   node tool/seed_mock_artists.mjs --clean  # Delete all 5 mock artists, schedules, usernames, users & 30 Storage images
 *   node tool/seed_mock_artists.mjs --verify # Verify all 5 artists exist in Firestore and their image URLs respond 200 OK
 */

import { execSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ASSETS_DIR = path.join(__dirname, 'mock_artist_assets');

const PROJECT_ID = 'flash-ink-app';
const STORAGE_BUCKET = 'flash-ink-app.firebasestorage.app';
const FIRESTORE_BASE = `https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const DEFAULT_TEST_STRIPE_ACCOUNT_ID = 'acct_1UPXLlBgBH2P9DOp';
const stripeArg = process.argv.find((arg) => arg.startsWith('--stripe-account='));
const TEST_STRIPE_ACCOUNT_ID = stripeArg
  ? stripeArg.split('=')[1].trim()
  : DEFAULT_TEST_STRIPE_ACCOUNT_ID;

function getAccessToken() {
  const token = execSync('gcloud auth print-access-token', {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  }).trim();
  if (!token) {
    throw new Error(
      'No gcloud access token found. Run `gcloud auth login` first.',
    );
  }
  return token;
}

const ACCESS_TOKEN = getAccessToken();

// Convert plain JS values into Firestore REST API typed Value objects.
function toFirestoreValue(val) {
  if (val === null || val === undefined) {
    return { nullValue: null };
  }
  if (typeof val === 'boolean') {
    return { booleanValue: val };
  }
  if (typeof val === 'number') {
    if (Number.isInteger(val)) {
      return { integerValue: String(val) };
    }
    return { doubleValue: val };
  }
  if (typeof val === 'string') {
    return { stringValue: val };
  }
  if (val instanceof Date) {
    return { timestampValue: val.toISOString() };
  }
  if (Array.isArray(val)) {
    return {
      arrayValue: {
        values: val.map((item) => toFirestoreValue(item)),
      },
    };
  }
  if (typeof val === 'object') {
    const fields = {};
    for (const [k, v] of Object.entries(val)) {
      if (v !== undefined) {
        fields[k] = toFirestoreValue(v);
      }
    }
    return { mapValue: { fields } };
  }
  return { stringValue: String(val) };
}

function toFirestoreDocument(obj) {
  const fields = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== undefined) {
      fields[k] = toFirestoreValue(v);
    }
  }
  return { fields };
}

async function firestoreSet(docPath, data) {
  const url = `${FIRESTORE_BASE}/${docPath}`;
  const res = await fetch(url, {
    method: 'PATCH',
    headers: {
      Authorization: `Bearer ${ACCESS_TOKEN}`,
      'Content-Type': 'application/json',
      'X-Goog-User-Project': PROJECT_ID,
    },
    body: JSON.stringify(toFirestoreDocument(data)),
  });
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Firestore PATCH ${docPath} failed (${res.status}): ${errText}`);
  }
  return res.json();
}

async function firestoreGet(docPath) {
  const url = `${FIRESTORE_BASE}/${docPath}`;
  const res = await fetch(url, {
    method: 'GET',
    headers: {
      Authorization: `Bearer ${ACCESS_TOKEN}`,
      'X-Goog-User-Project': PROJECT_ID,
    },
  });
  if (res.status === 404) return null;
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Firestore GET ${docPath} failed (${res.status}): ${errText}`);
  }
  return res.json();
}

async function firestoreDelete(docPath) {
  const url = `${FIRESTORE_BASE}/${docPath}`;
  const res = await fetch(url, {
    method: 'DELETE',
    headers: {
      Authorization: `Bearer ${ACCESS_TOKEN}`,
      'X-Goog-User-Project': PROJECT_ID,
    },
  });
  if (res.status === 404) return;
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Firestore DELETE ${docPath} failed (${res.status}): ${errText}`);
  }
}

async function uploadImageToStorage(localPath, destinationPath) {
  if (!fs.existsSync(localPath)) {
    throw new Error(`Missing local image asset: ${localPath}`);
  }
  const downloadToken = randomUUID();
  const ext = path.extname(localPath).toLowerCase();
  const contentType =
    ext === '.jpg' || ext === '.jpeg'
      ? 'image/jpeg'
      : ext === '.webp'
        ? 'image/webp'
        : 'image/png';

  const fileBytes = fs.readFileSync(localPath);
  const metadata = {
    name: destinationPath,
    contentType,
    cacheControl: 'public, max-age=31536000',
    metadata: {
      firebaseStorageDownloadTokens: downloadToken,
      isMockAccount: 'true',
    },
  };

  const boundary = `flash_ink_boundary_${randomUUID()}`;
  const part1 = Buffer.from(
    `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(metadata)}\r\n--${boundary}\r\nContent-Type: ${contentType}\r\n\r\n`,
    'utf8',
  );
  const part3 = Buffer.from(`\r\n--${boundary}--\r\n`, 'utf8');
  const body = Buffer.concat([part1, fileBytes, part3]);

  const uploadUrl = `https://storage.googleapis.com/upload/storage/v1/b/${encodeURIComponent(STORAGE_BUCKET)}/o?uploadType=multipart`;
  const res = await fetch(uploadUrl, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${ACCESS_TOKEN}`,
      'Content-Type': `multipart/related; boundary=${boundary}`,
      'Content-Length': String(body.length),
      'X-Goog-User-Project': PROJECT_ID,
    },
    body,
  });

  if (!res.ok) {
    const errText = await res.text();
    throw new Error(
      `Storage upload ${destinationPath} failed (${res.status}): ${errText}`,
    );
  }

  const encoded = encodeURIComponent(destinationPath);
  return `https://firebasestorage.googleapis.com/v0/b/${STORAGE_BUCKET}/o/${encoded}?alt=media&token=${downloadToken}`;
}

async function deleteStoragePrefix(prefix) {
  const listUrl = `https://storage.googleapis.com/storage/v1/b/${encodeURIComponent(STORAGE_BUCKET)}/o?prefix=${encodeURIComponent(prefix)}`;
  const res = await fetch(listUrl, {
    headers: {
      Authorization: `Bearer ${ACCESS_TOKEN}`,
      'X-Goog-User-Project': PROJECT_ID,
    },
  });
  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Storage list ${prefix} failed (${res.status}): ${errText}`);
  }
  const data = await res.json();
  const items = data.items || [];
  let count = 0;
  for (const item of items) {
    const delUrl = `https://storage.googleapis.com/storage/v1/b/${encodeURIComponent(STORAGE_BUCKET)}/o/${encodeURIComponent(item.name)}`;
    const delRes = await fetch(delUrl, {
      method: 'DELETE',
      headers: {
        Authorization: `Bearer ${ACCESS_TOKEN}`,
        'X-Goog-User-Project': PROJECT_ID,
      },
    });
    if (delRes.ok || delRes.status === 404) {
      count++;
    }
  }
  return count;
}

const DEFAULT_POLICIES = [
  {
    title: 'Deposits & Cancellations',
    description:
      'Non-refundable deposits apply toward your final tattoo total. Please give at least 48 hours notice to reschedule.',
    iconKey: 'deposit',
    isEnabled: true,
  },
  {
    title: 'Health & Day-of Prep',
    description:
      'Valid 18+ government photo ID required. Eat a solid meal, hydrate well, and avoid alcohol or blood thinners 24 hours prior.',
    iconKey: 'health',
    isEnabled: true,
  },
  {
    title: 'Studio Etiquette & Guests',
    description:
      'One support guest is welcome. Silent appointments are always honored upon request at booking.',
    iconKey: 'etiquette',
    isEnabled: true,
  },
  {
    title: 'Touch-ups',
    description:
      'One complimentary touch-up within 6 months of healing (excludes high-friction areas like hands, fingers, and feet).',
    iconKey: 'touchup',
    isEnabled: true,
  },
];

function coarsenCoord(val) {
  return Math.round(val * 100) / 100;
}

const now = new Date();
const bookingWindowStart = new Date(
  now.getFullYear(),
  now.getMonth(),
  now.getDate(),
).toISOString();
const bookingWindowEnd = new Date(
  now.getFullYear(),
  now.getMonth() + 3,
  now.getDate(),
).toISOString();

const MOCK_ARTISTS = [
  {
    id: 'mock_artist_pdx_1',
    name: 'Maren Solberg',
    username: 'marensolberg.ink',
    instagramHandle: '@marensolberg.ink',
    email: 'mock.maren.solberg@flash.ink',
    phoneNumber: '+15035550101',
    studioName: 'Fern & Needle Private Studio',
    studioType: 'Private Studio',
    isPrivateStudio: true,
    location: 'Portland, OR',
    city: 'Portland',
    state: 'OR',
    postalCode: '97209',
    privateStreetAddress: '1124 NW Glisan St, Suite 302, Portland, OR 97209',
    latitude: 45.5266,
    longitude: -122.6825,
    isBooksOpen: true,
    stripePayoutsReady: true,
    customRequestAvailable: true,
    rating: 4.9,
    minDeposit: 80,
    tags: ['Fine Line', 'Botanical', 'Female', 'Silent Appointment'],
    bio: 'Single-needle botanical & celestial fine-line artist in the Pearl District. Calm, sunlit private studio with silent appointments always available.',
    funFacts: [
      { label: 'Experience', value: '6 Years' },
      { label: 'Favorite Subject', value: 'PNW Ferns & Florals' },
      { label: 'Studio Vibe', value: 'Warm Tea & Lo-Fi' },
    ],
    workingDays: [2, 3, 4, 5, 6],
    startHour: 11,
    endHour: 18,
    flashArtworks: [
      {
        id: 'mock_flash_pdx_1_1',
        fileKey: 'flash_1',
        title: 'Crescent Sword Fern',
        price: 260,
        deposit: 80,
        status: 'available',
        dimensions: '4" x 7"',
        estimatedTime: '2.0 hrs',
        location: 'Inner Forearm / Ribs',
        category: 'Fine Line',
      },
      {
        id: 'mock_flash_pdx_1_2',
        fileKey: 'flash_2',
        title: 'Wild Hellebore Stem',
        price: 240,
        deposit: 80,
        status: 'available',
        dimensions: '3.5" x 6"',
        estimatedTime: '2.0 hrs',
        location: 'Upper Arm / Calf',
        category: 'Fine Line',
      },
      {
        id: 'mock_flash_pdx_1_3',
        fileKey: 'flash_3',
        title: 'Celestial Swallowtail Moth',
        price: 290,
        deposit: 80,
        status: 'repeatable',
        dimensions: '5" x 4.5"',
        estimatedTime: '2.5 hrs',
        location: 'Sternum / Shoulder Blade',
        category: 'Fine Line',
      },
      {
        id: 'mock_flash_pdx_1_4',
        fileKey: 'flash_4',
        title: 'Antique Lavender Mirror',
        price: 275,
        deposit: 80,
        status: 'available',
        dimensions: '3.5" x 6.5"',
        estimatedTime: '2.5 hrs',
        location: 'Outer Forearm / Bicep',
        category: 'Fine Line',
      },
    ],
  },
  {
    id: 'mock_artist_pdx_2',
    name: 'Kenji Takahashi',
    username: 'kenji.irezumi',
    instagramHandle: '@kenji.irezumi',
    email: 'mock.kenji.takahashi@flash.ink',
    phoneNumber: '+15035550102',
    studioName: 'Red Cedar Tattoo Co.',
    studioType: 'Street Shop',
    isPrivateStudio: false,
    location: 'Portland, OR',
    city: 'Portland',
    state: 'OR',
    postalCode: '97214',
    privateStreetAddress: '3612 SE Hawthorne Blvd, Portland, OR 97214',
    latitude: 45.5122,
    longitude: -122.6266,
    isBooksOpen: true,
    stripePayoutsReady: true,
    customRequestAvailable: true,
    rating: 5.0,
    minDeposit: 100,
    tags: ['Japanese', 'Neo-Traditional', 'BIPOC'],
    bio: 'Traditional Japanese irezumi & bold neo-traditional flash on Hawthorne. Built to flow with the body and age boldly for decades.',
    funFacts: [
      { label: 'Experience', value: '11 Years' },
      { label: 'Trained In', value: 'Osaka & Portland' },
      { label: 'Favorite Motif', value: 'Koi & Wind Bars' },
    ],
    workingDays: [3, 4, 5, 6, 7],
    startHour: 12,
    endHour: 20,
    flashArtworks: [
      {
        id: 'mock_flash_pdx_2_1',
        fileKey: 'flash_1',
        title: 'Crimson Koi & Sakura',
        price: 380,
        deposit: 100,
        status: 'available',
        dimensions: '6" x 10"',
        estimatedTime: '3.5 hrs',
        location: 'Forearm / Calf',
        category: 'Japanese',
      },
      {
        id: 'mock_flash_pdx_2_2',
        fileKey: 'flash_2',
        title: 'Hannya & Chrysanthemum',
        price: 420,
        deposit: 100,
        status: 'available',
        dimensions: '6.5" x 9"',
        estimatedTime: '4.0 hrs',
        location: 'Thigh / Upper Arm',
        category: 'Japanese',
      },
      {
        id: 'mock_flash_pdx_2_3',
        fileKey: 'flash_3',
        title: 'Cloud Crane & Sun Disc',
        price: 340,
        deposit: 100,
        status: 'repeatable',
        dimensions: '5.5" x 8"',
        estimatedTime: '3.0 hrs',
        location: 'Outer Arm / Shoulder',
        category: 'Neo-Traditional',
      },
      {
        id: 'mock_flash_pdx_2_4',
        fileKey: 'flash_4',
        title: 'Bamboo Tiger Stalking',
        price: 450,
        deposit: 120,
        status: 'claimed',
        dimensions: '7" x 11"',
        estimatedTime: '4.5 hrs',
        location: 'Thigh / Ribcage',
        category: 'Japanese',
      },
    ],
  },
  {
    id: 'mock_artist_pdx_3',
    name: 'Rowan Vance',
    username: 'rowan.blackwork',
    instagramHandle: '@rowan.blackwork',
    email: 'mock.rowan.vance@flash.ink',
    phoneNumber: '+15035550103',
    studioName: 'Nocturne Atelier',
    studioType: 'Private Studio',
    isPrivateStudio: true,
    location: 'Portland, OR',
    city: 'Portland',
    state: 'OR',
    postalCode: '97211',
    privateStreetAddress: '2145 NE Alberta St, Unit B, Portland, OR 97211',
    latitude: 45.5589,
    longitude: -122.6432,
    isBooksOpen: true,
    stripePayoutsReady: true,
    customRequestAvailable: false,
    rating: 4.9,
    minDeposit: 75,
    tags: ['Blackwork', 'Queer Artists', 'Silent Appointment'],
    bio: 'Woodcut engraving & dark ornamental blackwork out of Alberta Arts. Flash-only artist — every piece is drawn to be tattooed once unless marked repeatable.',
    funFacts: [
      { label: 'Experience', value: '5 Years' },
      { label: 'Inspiration', value: 'Medieval Woodcuts' },
      { label: 'Appointments', value: 'Flash Only' },
    ],
    workingDays: [1, 2, 4, 5],
    startHour: 11,
    endHour: 19,
    flashArtworks: [
      {
        id: 'mock_flash_pdx_3_1',
        fileKey: 'flash_1',
        title: 'Thorny Eye Dagger',
        price: 250,
        deposit: 75,
        status: 'available',
        dimensions: '4" x 8"',
        estimatedTime: '2.5 hrs',
        location: 'Forearm / Shin',
        category: 'Blackwork',
      },
      {
        id: 'mock_flash_pdx_3_2',
        fileKey: 'flash_2',
        title: 'Filigree Hawkmoth',
        price: 280,
        deposit: 75,
        status: 'available',
        dimensions: '6" x 4.5"',
        estimatedTime: '2.5 hrs',
        location: 'Sternum / Knee',
        category: 'Blackwork',
      },
      {
        id: 'mock_flash_pdx_3_3',
        fileKey: 'flash_3',
        title: 'Serpent Ring of Flame',
        price: 310,
        deposit: 75,
        status: 'available',
        dimensions: '5.5" x 7.5"',
        estimatedTime: '3.0 hrs',
        location: 'Outer Arm / Thigh',
        category: 'Blackwork',
      },
      {
        id: 'mock_flash_pdx_3_4',
        fileKey: 'flash_4',
        title: 'Sunburst Raven Skull',
        price: 290,
        deposit: 75,
        status: 'claimed',
        dimensions: '5" x 7"',
        estimatedTime: '2.5 hrs',
        location: 'Calf / Upper Arm',
        category: 'Blackwork',
      },
    ],
  },
  {
    id: 'mock_artist_pdx_4',
    name: 'Mateo Cruz',
    username: 'mateo.trad',
    instagramHandle: '@mateo.trad',
    email: 'mock.mateo.cruz@flash.ink',
    phoneNumber: '+15035550104',
    studioName: 'Rose City Iron & Ink',
    studioType: 'Street Shop',
    isPrivateStudio: false,
    location: 'Portland, OR',
    city: 'Portland',
    state: 'OR',
    postalCode: '97202',
    privateStreetAddress: '2840 SE Division St, Portland, OR 97202',
    latitude: 45.5048,
    longitude: -122.6361,
    isBooksOpen: true,
    stripePayoutsReady: true,
    customRequestAvailable: true,
    rating: 4.8,
    minDeposit: 60,
    tags: ['Traditional', 'BIPOC'],
    bio: 'Bold will hold. Classic American Traditional flash painted by hand on Division St. Walk-in energy with easy online booking.',
    funFacts: [
      { label: 'Experience', value: '9 Years' },
      { label: 'Favorite Pigments', value: 'Bold Black & Crimson' },
      { label: 'Shop Dog', value: 'Churro the Frenchie' },
    ],
    workingDays: [2, 3, 4, 5, 6],
    startHour: 12,
    endHour: 20,
    flashArtworks: [
      {
        id: 'mock_flash_pdx_4_1',
        fileKey: 'flash_1',
        title: 'Roaring Panther Head',
        price: 220,
        deposit: 60,
        status: 'available',
        dimensions: '4.5" x 5"',
        estimatedTime: '2.0 hrs',
        location: 'Bicep / Calf',
        category: 'Traditional',
      },
      {
        id: 'mock_flash_pdx_4_2',
        fileKey: 'flash_2',
        title: 'Steel Dagger & Red Rose',
        price: 240,
        deposit: 60,
        status: 'repeatable',
        dimensions: '4" x 7"',
        estimatedTime: '2.0 hrs',
        location: 'Forearm / Shin',
        category: 'Traditional',
      },
      {
        id: 'mock_flash_pdx_4_3',
        fileKey: 'flash_3',
        title: 'Starlight Swallow',
        price: 180,
        deposit: 60,
        status: 'repeatable',
        dimensions: '4" x 4"',
        estimatedTime: '1.5 hrs',
        location: 'Chest / Shoulder',
        category: 'Traditional',
      },
      {
        id: 'mock_flash_pdx_4_4',
        fileKey: 'flash_4',
        title: 'Sunburst Clipper Ship',
        price: 320,
        deposit: 80,
        status: 'available',
        dimensions: '6" x 8"',
        estimatedTime: '3.0 hrs',
        location: 'Thigh / Back',
        category: 'Traditional',
      },
    ],
  },
  {
    id: 'mock_artist_pdx_5',
    name: 'Camille Laurent',
    username: 'camille.realism',
    instagramHandle: '@camille.realism',
    email: 'mock.camille.laurent@flash.ink',
    phoneNumber: '+15035550105',
    studioName: 'Lumen Studio PDX',
    studioType: 'Private Studio',
    isPrivateStudio: true,
    location: 'Portland, OR',
    city: 'Portland',
    state: 'OR',
    postalCode: '97227',
    privateStreetAddress: '3918 N Mississippi Ave, Loft 4, Portland, OR 97227',
    latitude: 45.5515,
    longitude: -122.6756,
    isBooksOpen: false,
    stripePayoutsReady: true,
    customRequestAvailable: true,
    rating: 5.0,
    minDeposit: 120,
    tags: ['Realism', 'Female', 'Queer Artists'],
    bio: 'Black & grey micro-realism inspired by classical sculpture, fine art, and natural history. Books open quarterly — join the waitlist for early access.',
    funFacts: [
      { label: 'Experience', value: '8 Years' },
      { label: 'Background', value: 'Classical Charcoal Drawing' },
      { label: 'Next Drop', value: 'Quarterly Book Opening' },
    ],
    workingDays: [3, 4, 5, 6],
    startHour: 11,
    endHour: 18,
    flashArtworks: [
      {
        id: 'mock_flash_pdx_5_1',
        fileKey: 'flash_1',
        title: 'Marble Bust & Olive Sprig',
        price: 420,
        deposit: 120,
        status: 'available',
        dimensions: '4.5" x 7"',
        estimatedTime: '3.5 hrs',
        location: 'Inner Bicep / Forearm',
        category: 'Realism',
      },
      {
        id: 'mock_flash_pdx_5_2',
        fileKey: 'flash_2',
        title: 'Micro-Realism Monarch',
        price: 340,
        deposit: 120,
        status: 'available',
        dimensions: '3.5" x 4.5"',
        estimatedTime: '2.5 hrs',
        location: 'Collarbone / Upper Arm',
        category: 'Realism',
      },
      {
        id: 'mock_flash_pdx_5_3',
        fileKey: 'flash_3',
        title: 'Antique Filigree Locket',
        price: 360,
        deposit: 120,
        status: 'claimed',
        dimensions: '3" x 4.5"',
        estimatedTime: '3.0 hrs',
        location: 'Sternum / Forearm',
        category: 'Realism',
      },
      {
        id: 'mock_flash_pdx_5_4',
        fileKey: 'flash_4',
        title: 'Anatomical Heart & Roses',
        price: 480,
        deposit: 120,
        status: 'claimed',
        dimensions: '5" x 7.5"',
        estimatedTime: '4.0 hrs',
        location: 'Ribs / Outer Arm',
        category: 'Realism',
      },
    ],
  },
];

function findLocalAsset(artistId, fileKey) {
  const dir = path.join(ASSETS_DIR, artistId);
  for (const ext of ['.jpg', '.jpeg', '.png', '.webp']) {
    const candidate = path.join(dir, `${fileKey}${ext}`);
    if (fs.existsSync(candidate)) return candidate;
  }
  throw new Error(
    `Could not find local image for ${artistId}/${fileKey} in ${dir}`,
  );
}

async function seedAll() {
  console.log(
    `Seeding ${MOCK_ARTISTS.length} Portland mock artists into ${PROJECT_ID}...`,
  );

  for (const artist of MOCK_ARTISTS) {
    console.log(`\n-> Processing ${artist.name} (${artist.id})...`);

    const avatarLocal = findLocalAsset(artist.id, 'avatar');
    const bannerLocal = findLocalAsset(artist.id, 'banner');
    const avatarExt = path.extname(avatarLocal) || '.jpg';
    const bannerExt = path.extname(bannerLocal) || '.jpg';

    const avatarUrl = await uploadImageToStorage(
      avatarLocal,
      `artist_profiles/${artist.id}/avatar${avatarExt}`,
    );
    const bannerUrl = await uploadImageToStorage(
      bannerLocal,
      `artist_profiles/${artist.id}/banner${bannerExt}`,
    );

    const uploadedFlashes = [];
    for (const flash of artist.flashArtworks) {
      const flashLocal = findLocalAsset(artist.id, flash.fileKey);
      const flashExt = path.extname(flashLocal) || '.jpg';
      const imageUrl = await uploadImageToStorage(
        flashLocal,
        `artists/${artist.id}/flash/${flash.id}${flashExt}`,
      );
      uploadedFlashes.push({
        id: flash.id,
        artistId: artist.id,
        artistName: artist.name,
        title: flash.title,
        imageUrl,
        price: flash.price,
        deposit: flash.deposit,
        status: flash.status,
        dimensions: flash.dimensions,
        estimatedTime: flash.estimatedTime,
        location: flash.location,
        category: flash.category,
        isExclusive: flash.status !== 'repeatable',
      });
    }

    const previewImages = uploadedFlashes.map((f) => f.imageUrl).slice(0, 4);
    const availablePieces = uploadedFlashes.filter(
      (f) => f.status !== 'claimed',
    ).length;

    const publicLat = artist.isPrivateStudio
      ? coarsenCoord(artist.latitude)
      : artist.latitude;
    const publicLng = artist.isPrivateStudio
      ? coarsenCoord(artist.longitude)
      : artist.longitude;

    const fullStudioInfo = {
      name: artist.studioName,
      formattedAddress: artist.privateStreetAddress,
      city: artist.city,
      state: artist.state,
      postalCode: artist.postalCode,
      latitude: artist.latitude,
      longitude: artist.longitude,
      isPrivateStudio: artist.isPrivateStudio,
      studioType: artist.studioType,
    };

    const publicStudioInfo = {
      name: artist.studioName,
      formattedAddress: artist.isPrivateStudio
        ? `${artist.city}, ${artist.state}`
        : artist.privateStreetAddress,
      city: artist.city,
      state: artist.state,
      postalCode: artist.isPrivateStudio ? '' : artist.postalCode,
      latitude: publicLat,
      longitude: publicLng,
      isPrivateStudio: artist.isPrivateStudio,
      studioType: artist.studioType,
    };

    const booksSchedule = {
      isBooksOpen: artist.isBooksOpen,
      isEarlyAccessOnly: false,
      earlyAccessEndsAt: null,
      earlyAccessHours: 24,
      notifyWaitlistOnPublic: true,
      bookingWindowStart,
      bookingWindowEnd,
      hasBookingWindow: true,
      workingDays: artist.workingDays,
      blockedDates: [],
      openOverrideDates: [],
      minLeadTimeHours: 24,
      maxWorkingDaysPerWeek: null,
      bookedSlots: [],
      heldSlots: [],
      startHour: artist.startHour,
      startMinute: 0,
      endHour: artist.endHour,
      endMinute: 0,
      slotDurationMinutes: 120,
      bufferDurationMinutes: 60,
      preventDeadGaps: true,
      minBookableSessionMinutes: 60,
      defaultDepositAmount: artist.minDeposit,
      acceptFlash: true,
      acceptCustom: artist.customRequestAvailable,
      acceptTouchUps: true,
      touchUpDurationMinutes: 30,
      touchUpBufferMinutes: 30,
      touchUpWindowMonths: 6,
      touchUpFeeDollars: 0,
      locationNote: `${artist.studioName} • ${artist.location}`,
    };

    const ts = new Date();

    await Promise.all([
      firestoreSet(`artists/${artist.id}`, {
        id: artist.id,
        name: artist.name,
        displayName: artist.name,
        username: artist.username,
        instagramHandle: artist.instagramHandle,
        studioName: artist.studioName,
        avatarUrl,
        photoUrl: avatarUrl,
        bannerUrl,
        isBooksOpen: artist.isBooksOpen,
        stripePayoutsReady: artist.stripePayoutsReady,
        location: artist.location,
        city: artist.city,
        state: artist.state,
        studioType: artist.studioType,
        isPrivateStudio: artist.isPrivateStudio,
        latitude: publicLat,
        longitude: publicLng,
        profileCompleted: true,
        rating: artist.rating,
        availablePieces,
        minDeposit: artist.minDeposit,
        images: previewImages,
        previewImages,
        isFavorited: false,
        tags: artist.tags,
        flashArtworks: uploadedFlashes,
        bio: artist.bio,
        funFacts: artist.funFacts,
        policies: DEFAULT_POLICIES,
        isVerifiedStudio: true,
        customRequestAvailable: artist.customRequestAvailable,
        studioInformation: publicStudioInfo,
        booksSchedule,
        isMockAccount: true,
        createdAt: ts,
        updatedAt: ts,
      }),
      firestoreSet(`artists/${artist.id}/private/settings`, {
        email: artist.email,
        phoneNumber: artist.phoneNumber,
        fullStudioInformation: fullStudioInfo,
        streetAddress: artist.privateStreetAddress,
        flashBookingConfirmationEnabled: true,
        flashBookingConfirmationMessage: `Thanks for booking with ${artist.name}! Please arrive 10 minutes early, eat beforehand, and bring a valid photo ID.`,
        isMockAccount: true,
        updatedAt: ts,
      }),
      firestoreSet(`artists/${artist.id}/private/financials`, {
        stripeAccountId: TEST_STRIPE_ACCOUNT_ID,
        payoutsEnabled: true,
        chargesEnabled: true,
        detailsSubmitted: true,
        externalAccountLabel: 'Stripe Test Bank •••• 6789',
        isMockAccount: true,
        updatedAt: ts,
      }),
      firestoreSet(`users/${artist.id}`, {
        uid: artist.id,
        role: 'artist',
        onboardingRole: 'artist',
        activeMode: 'artist',
        displayName: artist.name,
        username: artist.username,
        instagramHandle: artist.instagramHandle,
        email: artist.email,
        photoUrl: avatarUrl,
        photoURL: avatarUrl,
        bio: artist.bio,
        profileCompleted: true,
        isAnonymous: false,
        latitude: publicLat,
        longitude: publicLng,
        cityState: artist.location,
        isMockAccount: true,
        createdAt: ts,
        updatedAt: ts,
      }),
      firestoreSet(`usernames/${artist.username.toLowerCase()}`, {
        uid: artist.id,
        username: artist.username,
        normalized: artist.username.toLowerCase(),
        isMockAccount: true,
        updatedAt: ts,
      }),
      firestoreSet(`artist_schedules/${artist.id}`, {
        ...booksSchedule,
        artistId: artist.id,
        isMockAccount: true,
        updatedAt: ts.toISOString(),
      }),
    ]);

    console.log(
      `   Seeded ${artist.name} (${artist.studioName}) — 6 images uploaded, 5 Firestore docs written.`,
    );
  }

  console.log('\nDone! All 5 Portland mock artists are live in Firestore.');
}

async function verifyAll() {
  console.log(`Verifying ${MOCK_ARTISTS.length} Portland mock artists in ${PROJECT_ID}...`);
  let okCount = 0;
  for (const artist of MOCK_ARTISTS) {
    const doc = await firestoreGet(`artists/${artist.id}`);
    const sched = await firestoreGet(`artist_schedules/${artist.id}`);
    if (!doc || !sched) {
      throw new Error(`Missing Firestore docs for ${artist.id}`);
    }
    const avatarUrl = doc.fields?.avatarUrl?.stringValue;
    const bannerUrl = doc.fields?.bannerUrl?.stringValue;
    const flashes = doc.fields?.flashArtworks?.arrayValue?.values || [];
    const urls = [
      avatarUrl,
      bannerUrl,
      ...flashes.map((f) => f.mapValue?.fields?.imageUrl?.stringValue),
    ].filter(Boolean);

    for (const u of urls) {
      const head = await fetch(u, { method: 'HEAD' });
      if (!head.ok) {
        throw new Error(`Image URL failed (${head.status}) for ${artist.id}: ${u}`);
      }
    }
    console.log(
      `   OK ${artist.name} (${artist.id}): profileCompleted=${doc.fields?.profileCompleted?.booleanValue}, isBooksOpen=${doc.fields?.isBooksOpen?.booleanValue}, ${urls.length}/6 image URLs HTTP 200`,
    );
    okCount++;
  }
  console.log(`\nVerified ${okCount}/${MOCK_ARTISTS.length} artists cleanly!`);
}

async function cleanAll() {
  console.log(
    `Cleaning up ${MOCK_ARTISTS.length} Portland mock artists from ${PROJECT_ID}...`,
  );

  for (const artist of MOCK_ARTISTS) {
    console.log(`\n-> Removing ${artist.name} (${artist.id})...`);
    await Promise.all([
      firestoreDelete(`artists/${artist.id}/private/settings`),
      firestoreDelete(`artists/${artist.id}/private/financials`),
      firestoreDelete(`artists/${artist.id}`),
      firestoreDelete(`users/${artist.id}`),
      firestoreDelete(`usernames/${artist.username.toLowerCase()}`),
      firestoreDelete(`artist_schedules/${artist.id}`),
    ]);

    const deleted1 = await deleteStoragePrefix(`artist_profiles/${artist.id}/`);
    const deleted2 = await deleteStoragePrefix(`artists/${artist.id}/flash/`);
    console.log(
      `   Deleted Firestore docs and ${deleted1 + deleted2} Storage file(s).`,
    );
  }

  console.log('\nCleanup complete! All 5 mock artists have been removed.');
}

const isClean = process.argv.includes('--clean');
const isVerify = process.argv.includes('--verify');
const action = isClean ? cleanAll : isVerify ? verifyAll : seedAll;

action().catch((err) => {
  console.error('\nError:', err.message || err);
  process.exit(1);
});
