import { Router, Request, Response } from 'express';
import { createGoal, updateGoal, deleteGoal, declineGoal, listGoals, getGoal } from '../services/goals.js';
import { CreateGoalSchema, UpdateGoalSchema } from '../types/index.js';
import { retiredRoute } from './auth.js';

export const goalsRouter = Router();

// POST /goals - Create a new goal
goalsRouter.post('/', async (req: Request, res: Response) => {
  try {
    const user = (req as any).user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }

    const validationResult = CreateGoalSchema.safeParse(req.body);
    if (!validationResult.success) {
      res.status(400).json({
        success: false,
        error: 'Invalid request',
        details: validationResult.error.issues,
      });
      return;
    }

    const { title, description } = validationResult.data;
    const goal = await createGoal(user.id, title, description);

    res.status(201).json({
      success: true,
      data: goal,
    });
  } catch (error) {
    console.error('Create goal error:', error);
    res.status(500).json({
      success: false,
      error: error instanceof Error ? error.message : 'Failed to create goal',
    });
  }
});

// GET /goals - List all goals
goalsRouter.get('/', async (req: Request, res: Response) => {
  try {
    const user = (req as any).user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }

    const activeOnly = req.query.activeOnly === 'true';
    const goals = await listGoals(user.id, activeOnly);

    res.json({
      success: true,
      data: goals,
    });
  } catch (error) {
    console.error('List goals error:', error);
    res.status(500).json({
      success: false,
      error: error instanceof Error ? error.message : 'Failed to list goals',
    });
  }
});

// GET /goals/:id - Get a single goal
goalsRouter.get('/:id', async (req: Request, res: Response) => {
  try {
    const user = (req as any).user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }

    const goal = await getGoal(req.params.id!, user.id);
    if (!goal) {
      res.status(404).json({ success: false, error: 'Goal not found' });
      return;
    }

    res.json({ success: true, data: goal });
  } catch (error) {
    console.error('Get goal error:', error);
    res.status(500).json({
      success: false,
      error: error instanceof Error ? error.message : 'Failed to get goal',
    });
  }
});

// PATCH /goals/:id - Update a goal
goalsRouter.patch('/:id', async (req: Request, res: Response) => {
  try {
    const user = (req as any).user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }

    const validationResult = UpdateGoalSchema.safeParse(req.body);
    if (!validationResult.success) {
      res.status(400).json({
        success: false,
        error: 'Invalid request',
        details: validationResult.error.issues,
      });
      return;
    }

    const goal = await updateGoal(req.params.id!, user.id, validationResult.data);

    res.json({ success: true, data: goal });
  } catch (error) {
    console.error('Update goal error:', error);
    res.status(500).json({
      success: false,
      error: error instanceof Error ? error.message : 'Failed to update goal',
    });
  }
});

// POST /goals/:id/decline - The user pruned this goal off the onboarding checklist.
// Deactivates it and keeps the desire as a pending goal candidate for the pipeline.
goalsRouter.post('/:id/decline', async (req: Request, res: Response) => {
  try {
    const user = (req as any).user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }

    const goal = await getGoal(req.params.id!, user.id);
    if (!goal) {
      res.status(404).json({ success: false, error: 'Goal not found' });
      return;
    }

    const declined = await declineGoal(req.params.id!, user.id);

    res.json({ success: true, data: declined });
  } catch (error) {
    console.error('Decline goal error:', error);
    res.status(500).json({
      success: false,
      error: error instanceof Error ? error.message : 'Failed to decline goal',
    });
  }
});

// POST /goals/extract, /goals/extract-and-save and /goals/synthesize - RETIRED (TestFlight audit M3, 3 Dec). They
// called OpenAI (and the brain) with no per-user cap, only the global IP limit. The live app never calls them: its
// goals come through /v2 doors. 410 for any app version that still does, as /claude and /speech answer. The admin
// dashboard keeps its own preview routes behind the admin secret.
goalsRouter.post(['/extract', '/extract-and-save', '/synthesize'], retiredRoute);

// DELETE /goals/:id - Delete a goal
goalsRouter.delete('/:id', async (req: Request, res: Response) => {
  try {
    const user = (req as any).user;
    if (!user) {
      res.status(401).json({ success: false, error: 'Unauthorized' });
      return;
    }

    await deleteGoal(req.params.id!, user.id);

    res.json({ success: true, message: 'Goal deleted' });
  } catch (error) {
    console.error('Delete goal error:', error);
    res.status(500).json({
      success: false,
      error: error instanceof Error ? error.message : 'Failed to delete goal',
    });
  }
});
