#include <stdio.h>
#include <stdlib.h>

typedef struct Node {
  struct Node *left, *right;
} Node;

static Node *bottomUp(int depth) {
  Node *node = malloc(sizeof(Node));
  if (depth > 0) {
    node->left = bottomUp(depth - 1);
    node->right = bottomUp(depth - 1);
  } else {
    node->left = NULL;
    node->right = NULL;
  }
  return node;
}

static int check(const Node *node) {
  if (node->left == NULL) return 1;
  return 1 + check(node->left) + check(node->right);
}

static void release(Node *node) {
  if (node->left != NULL) {
    release(node->left);
    release(node->right);
  }
  free(node);
}

int main(int argc, char **argv) {
  int n = atoi(argv[1]);
  int minDepth = 4;
  int maxDepth = n > minDepth + 2 ? n : minDepth + 2;
  Node *stretch = bottomUp(maxDepth + 1);
  printf("stretch tree of depth %d\t check: %d\n", maxDepth + 1, check(stretch));
  release(stretch);
  Node *longLived = bottomUp(maxDepth);
  for (int depth = minDepth; depth <= maxDepth; depth += 2) {
    int iterations = 1 << (maxDepth - depth + minDepth);
    int sum = 0;
    for (int i = 0; i < iterations; i++) {
      Node *tree = bottomUp(depth);
      sum += check(tree);
      release(tree);
    }
    printf("%d\t trees of depth %d\t check: %d\n", iterations, depth, sum);
  }
  printf("long lived tree of depth %d\t check: %d\n", maxDepth, check(longLived));
  release(longLived);
  return 0;
}
