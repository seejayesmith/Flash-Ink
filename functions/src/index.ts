// Ensure Firebase Admin SDK is initialized once at entrypoint load.
import './firebase';

export { completeArtistOnboarding, verifyDateOfBirth } from './onboarding';
export {
  createPaymentIntent,
  releaseCheckoutLock,
  cleanupAbandonedCheckouts,
  stripeConnectWebhook,
  createStripeConnectAccountLink,
  syncStripeConnectStatus,
  createStripeExpressLoginLink,
  stripeConnectRedirect,
} from './payments';
export {
  setArtistRoleClaim,
  requestRecoveryOtp,
  verifyRecoveryOtp,
  deleteUserAccount,
  deleteGuestSession,
  cleanupStaleGuestSessions,
} from './auth';
export {
  dispatchPushNotification,
  onChatMessageCreated,
  onArtistFlashDrop,
  onArtistBooksOpened,
} from './notifications';
export { dispatchAppointmentReminders } from './reminders';
export {
  syncArtistBookedSlotsOnAppointment,
  syncArtistBookedSlotsOnBooking,
} from './schedule';
export { bookFreeTouchUp } from './touchups';
export { generateCheckInCode, releaseEscrowPayout } from './escrow';
export { cancelBookingWithRefund } from './refunds';
export {
  getArtistStripeEarnings,
  createArtistInstantPayout,
} from './earnings';
