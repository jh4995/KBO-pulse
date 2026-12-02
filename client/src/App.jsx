import { BrowserRouter, Route, Routes } from 'react-router-dom';
import Layout from './Layout';
import TodayPage from './pages/TodayPage';
import ArchivePage from './pages/ArchivePage';
import VotePage from './pages/VotePage';
import RankingPage from './pages/RankingPage';
import StatsPage from './pages/StatsPage';

export default function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route element={<Layout />}>
          <Route path="/" element={<TodayPage />} />
          <Route path="/archive" element={<ArchivePage />} />
          <Route path="/games/:gameId/vote" element={<VotePage />} />
          <Route path="/games/:gameId/ranking" element={<RankingPage />} />
          <Route path="/stats" element={<StatsPage />} />
        </Route>
      </Routes>
    </BrowserRouter>
  );
}
