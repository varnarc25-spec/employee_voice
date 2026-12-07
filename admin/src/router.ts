import { createRouter, createWebHistory } from "vue-router";
import { signedIn } from "./api";
import { useSession } from "./stores/session";
import LoginView from "./views/LoginView.vue";
import ForgotPasswordView from "./views/ForgotPasswordView.vue";
import ResetPasswordView from "./views/ResetPasswordView.vue";
import ChangePasswordView from "./views/ChangePasswordView.vue";
import AuthCallbackView from "./views/AuthCallbackView.vue";
import ShellView from "./views/ShellView.vue";
import DashboardView from "./views/DashboardView.vue";
import VerificationsView from "./views/VerificationsView.vue";
import ModerationView from "./views/ModerationView.vue";
import AppealsView from "./views/AppealsView.vue";
import PollsView from "./views/PollsView.vue";
import AnnouncementsView from "./views/AnnouncementsView.vue";
import PrivacyView from "./views/PrivacyView.vue";
import AuditView from "./views/AuditView.vue";
import ConsentView from "./views/ConsentView.vue";
import LocationsView from "./views/LocationsView.vue";
import DatabaseView from "./views/DatabaseView.vue";
import MembersView from "./views/MembersView.vue";
import ElectionReportsView from "./views/ElectionReportsView.vue";
import AffidavitsView from "./views/AffidavitsView.vue";
import ElectionReportDetailView from "./views/ElectionReportDetailView.vue";
import ElectionWorkbookView from "./views/ElectionWorkbookView.vue";
import ElectionStatesView from "./views/ElectionStatesView.vue";
import SchemeLinksView from "./views/SchemeLinksView.vue";
import PortalLogosView from "./views/PortalLogosView.vue";
import AppSettingsView from "./views/AppSettingsView.vue";
import AccessView from "./views/AccessView.vue";
import IncomeTaxStatisticsView from "./views/IncomeTaxStatisticsView.vue";
import IncomeTaxArticlesView from "./views/IncomeTaxArticlesView.vue";
import NewsDeskView from "./views/NewsDeskView.vue";
import ReferralsView from "./views/ReferralsView.vue";
import TaxRulesView from "./views/TaxRulesView.vue";
import TaxServicesView from "./views/TaxServicesView.vue";

const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: "/login", component: LoginView },
    { path: "/forgot-password", component: ForgotPasswordView },
    { path: "/reset-password", component: ResetPasswordView },
    { path: "/auth/callback", component: AuthCallbackView },
    {
      path: "/",
      component: ShellView,
      children: [
        { path: "", component: DashboardView },
        { path: "locations", component: LocationsView },
        { path: "database", component: DatabaseView },
        { path: "schemes", component: SchemeLinksView },
        { path: "logos", component: PortalLogosView },
        { path: "settings", component: AppSettingsView },
        { path: "members", component: MembersView },
        { path: "affidavits", component: AffidavitsView },
        { path: "elections", component: ElectionReportsView },
        { path: "elections/:id/files/:fileId", component: ElectionWorkbookView },
        { path: "elections/:id", component: ElectionReportDetailView },
        { path: "election-states", component: ElectionStatesView },
        { path: "income-tax/statistics", component: IncomeTaxStatisticsView },
        { path: "income-tax/articles", component: IncomeTaxArticlesView },
        { path: "income-tax/rules", component: TaxRulesView },
        { path: "tax-services", component: TaxServicesView },
        { path: "referrals", component: ReferralsView },
        { path: "verifications", component: VerificationsView },
        { path: "moderation", component: ModerationView },
        { path: "appeals", component: AppealsView },
        { path: "polls", component: PollsView },
        { path: "announcements", component: AnnouncementsView },
        { path: "news", component: NewsDeskView },
        { path: "privacy", component: PrivacyView },
        { path: "audit", component: AuditView },
        { path: "access", component: AccessView },
        { path: "consent", component: ConsentView },
        { path: "password", component: ChangePasswordView },
      ],
    },
  ],
});

const publicPaths = new Set(["/login", "/forgot-password", "/reset-password", "/auth/callback"]);

router.beforeEach(async (to) => {
  const session = useSession();
  if (publicPaths.has(to.path)) {
    if (to.path === "/login" && signedIn() && (await session.load())) return "/";
    return true;
  }
  if (!signedIn()) return "/login";
  if (!session.me && !(await session.load())) return "/login";
  return true;
});

export default router;
